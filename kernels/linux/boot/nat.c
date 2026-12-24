// SPDX-License-Identifier: 0BSD
// The check "nat" (init.c): NAT rules of nf_tables for IPv4 and for IPv6
// (T-097). For each family it makes a table with a MASQUERADE rule and a
// rule that redirects port 4001 to port 4002, then connects to port 4001 of
// the loopback address: a listener on port 4002 must take the connection.
// Without the rules the same connect() must fail.
#include <arpa/inet.h>
#include <errno.h>
#include <linux/netfilter.h>
#include <linux/netfilter/nf_tables.h>
#include <linux/netfilter/nfnetlink.h>
#include <linux/netlink.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include "kcheck.h"

#define FROM 4001
#define TO 4002

// One netlink batch in the making.
static union {
	struct nlmsghdr h;
	char b[8192];
} buf;
static int len, seq, msg;	// msg: the offset of the open message

static void raw(const void *p, int n)
{
	memcpy(buf.b + len, p, n);
	len = NLMSG_ALIGN(len + n);
}

static void msg_begin(int type, int flags, int family, int res)
{
	struct nlmsghdr h = {.nlmsg_type = type, .nlmsg_flags = NLM_F_REQUEST | flags, .nlmsg_seq = ++seq};
	struct nfgenmsg g = {.nfgen_family = family, .res_id = htons(res)};

	msg = len;
	raw(&h, sizeof(h));
	raw(&g, sizeof(g));
}

static void msg_end(void)
{
	((struct nlmsghdr *)(buf.b + msg))->nlmsg_len = len - msg;
}

static void attr(int type, const void *p, int n)
{
	struct nlattr a = {.nla_type = type, .nla_len = NLA_HDRLEN + n};

	raw(&a, sizeof(a));
	raw(p, n);
}

static void attr_str(int type, const char *s) { attr(type, s, strlen(s) + 1); }
static void attr_be32(int type, unsigned int v) { v = htonl(v); attr(type, &v, sizeof(v)); }

static int nest(int type)
{
	int at = len;

	attr(type | NLA_F_NESTED, NULL, 0);
	return at;
}

static void nest_end(int at)
{
	((struct nlattr *)(buf.b + at))->nla_len = len - at;
}

// Begin an expression: its two open nests go to at[].
static void expr(const char *name, int at[2])
{
	at[0] = nest(NFTA_LIST_ELEM);
	attr_str(NFTA_EXPR_NAME, name);
	at[1] = nest(NFTA_EXPR_DATA);
}

static void expr_end(const int at[2])
{
	nest_end(at[1]);
	nest_end(at[0]);
}

// Compare register 1 with n bytes, or load them into it.
static void bytes(const char *name, int sreg, int dtype, const void *p, int n)
{
	int at[2], d;

	expr(name, at);
	attr_be32(sreg, NFT_REG_1);
	if (dtype == NFTA_CMP_DATA)
		attr_be32(NFTA_CMP_OP, NFT_CMP_EQ);
	d = nest(dtype);
	attr(NFTA_DATA_VALUE, p, n);
	nest_end(d);
	expr_end(at);
}

static void chain(int family, const char *name, int hook, int prio)
{
	int at;

	msg_begin(NFNL_SUBSYS_NFTABLES << 8 | NFT_MSG_NEWCHAIN, NLM_F_CREATE | NLM_F_ACK, family, 0);
	attr_str(NFTA_CHAIN_TABLE, "podos");
	attr_str(NFTA_CHAIN_NAME, name);
	at = nest(NFTA_CHAIN_HOOK);
	attr_be32(NFTA_HOOK_HOOKNUM, hook);
	attr_be32(NFTA_HOOK_PRIORITY, prio);
	nest_end(at);
	attr_str(NFTA_CHAIN_TYPE, "nat");
	msg_end();
}

static int rule(int family, const char *name)
{
	msg_begin(NFNL_SUBSYS_NFTABLES << 8 | NFT_MSG_NEWRULE, NLM_F_CREATE | NLM_F_APPEND | NLM_F_ACK, family, 0);
	attr_str(NFTA_RULE_TABLE, "podos");
	attr_str(NFTA_RULE_CHAIN, name);
	return nest(NFTA_RULE_EXPRESSIONS);
}

// Send the batch and read n answers: 0, or the first error.
static int commit(int fd, int n)
{
	struct sockaddr_nl to = {.nl_family = AF_NETLINK};
	static char in[8192] __attribute__((aligned(8)));
	int err = 0;

	if (sendto(fd, buf.b, len, 0, (void *)&to, sizeof(to)) != len)
		return errno;
	while (n > 0) {
		int got = recv(fd, in, sizeof(in), 0);

		if (got < 0)
			return err ? err : errno;
		for (struct nlmsghdr *h = (void *)in; NLMSG_OK(h, (unsigned int)got); h = NLMSG_NEXT(h, got)) {
			if (h->nlmsg_type != NLMSG_ERROR)
				continue;
			n--;
			if (!err)
				err = -((struct nlmsgerr *)NLMSG_DATA(h))->error;
		}
	}
	return err;
}

static int rules(int fd, int family)
{
	unsigned char tcp = IPPROTO_TCP;
	unsigned short from = htons(FROM), to = htons(TO);
	unsigned int link = 1000000;	// no such link
	int at[2], ex;

	len = 0;
	msg_begin(NFNL_MSG_BATCH_BEGIN, 0, AF_UNSPEC, NFNL_SUBSYS_NFTABLES);
	msg_end();
	msg_begin(NFNL_SUBSYS_NFTABLES << 8 | NFT_MSG_NEWTABLE, NLM_F_CREATE | NLM_F_ACK, family, 0);
	attr_str(NFTA_TABLE_NAME, "podos");
	msg_end();
	chain(family, "out", NF_INET_LOCAL_OUT, -100);
	chain(family, "post", NF_INET_POST_ROUTING, 100);

	// Not for lo: MASQUERADE drops a packet when the link has no address of
	// global scope.
	ex = rule(family, "post");
	expr("meta", at);
	attr_be32(NFTA_META_DREG, NFT_REG_1);
	attr_be32(NFTA_META_KEY, NFT_META_OIF);
	expr_end(at);
	bytes("cmp", NFTA_CMP_SREG, NFTA_CMP_DATA, &link, sizeof(link));
	expr("masq", at);
	expr_end(at);
	nest_end(ex);
	msg_end();

	ex = rule(family, "out");
	expr("meta", at);
	attr_be32(NFTA_META_DREG, NFT_REG_1);
	attr_be32(NFTA_META_KEY, NFT_META_L4PROTO);
	expr_end(at);
	bytes("cmp", NFTA_CMP_SREG, NFTA_CMP_DATA, &tcp, sizeof(tcp));
	expr("payload", at);
	attr_be32(NFTA_PAYLOAD_DREG, NFT_REG_1);
	attr_be32(NFTA_PAYLOAD_BASE, NFT_PAYLOAD_TRANSPORT_HEADER);
	attr_be32(NFTA_PAYLOAD_OFFSET, 2);
	attr_be32(NFTA_PAYLOAD_LEN, 2);
	expr_end(at);
	bytes("cmp", NFTA_CMP_SREG, NFTA_CMP_DATA, &from, sizeof(from));
	bytes("immediate", NFTA_IMMEDIATE_DREG, NFTA_IMMEDIATE_DATA, &to, sizeof(to));
	expr("redir", at);
	attr_be32(NFTA_REDIR_REG_PROTO_MIN, NFT_REG_1);
	expr_end(at);
	nest_end(ex);
	msg_end();

	msg_begin(NFNL_MSG_BATCH_END, 0, AF_UNSPEC, NFNL_SUBSYS_NFTABLES);
	msg_end();
	return commit(fd, 5);
}

static void drop(int fd, int family)
{
	len = 0;
	msg_begin(NFNL_MSG_BATCH_BEGIN, 0, AF_UNSPEC, NFNL_SUBSYS_NFTABLES);
	msg_end();
	msg_begin(NFNL_SUBSYS_NFTABLES << 8 | NFT_MSG_DELTABLE, NLM_F_ACK, family, 0);
	attr_str(NFTA_TABLE_NAME, "podos");
	msg_end();
	msg_begin(NFNL_MSG_BATCH_END, 0, AF_UNSPEC, NFNL_SUBSYS_NFTABLES);
	msg_end();
	commit(fd, 1);
}

static socklen_t addr(int family, int port, struct sockaddr_storage *ss)
{
	struct sockaddr_in6 *s6 = (void *)ss;
	struct sockaddr_in *s4 = (void *)ss;

	memset(ss, 0, sizeof(*ss));
	ss->ss_family = family;
	if (family == AF_INET6) {
		s6->sin6_port = htons(port);
		s6->sin6_addr = in6addr_loopback;
		return sizeof(*s6);
	}
	s4->sin_port = htons(port);
	s4->sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	return sizeof(*s4);
}

// 0 when a connection to port FROM of the loopback address opens in 5 s.
static int try_connect(int family)
{
	struct timeval tv = {.tv_sec = 5};
	struct sockaddr_storage ss;
	socklen_t n = addr(family, FROM, &ss);
	int fd = socket(family, SOCK_STREAM | SOCK_CLOEXEC, 0), e;

	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
	e = connect(fd, (void *)&ss, n) ? errno : 0;
	close(fd);
	return e;
}

static int family_check(int fd, int family)
{
	int l = socket(family, SOCK_STREAM | SOCK_CLOEXEC, 0), v = family == AF_INET6 ? 6 : 4, e, c;
	struct sockaddr_storage ss;
	socklen_t n = addr(family, TO, &ss);
	struct pollfd p = {.fd = l, .events = POLLIN};

	if (l < 0 || bind(l, (void *)&ss, n) != 0 || listen(l, 4) != 0) {
		printf("podos-boot: nat: IPv%d: no listener: %s\n", v, strerror(errno));
		close(l);
		return 1;
	}
	e = try_connect(family);
	if (e != ECONNREFUSED) {
		printf("podos-boot: nat: IPv%d: with no rule: %s, not a refusal\n", v, e ? strerror(e) : "a connection");
		close(l);
		return 1;
	}
	e = rules(fd, family);
	if (e) {
		printf("podos-boot: nat: IPv%d: the rules masquerade and redirect: %s\n", v, strerror(e));
		close(l);
		return 1;
	}
	e = try_connect(family);
	c = e || poll(&p, 1, 5000) != 1 ? -1 : accept(l, NULL, NULL);
	if (c < 0)
		printf("podos-boot: nat: IPv%d: the redirected connection: %s\n", v, e ? strerror(e) : "not at the listener");
	close(c);
	drop(fd, family);
	close(l);
	return c < 0;
}

int nat_check(void)
{
	struct sockaddr_nl me = {.nl_family = AF_NETLINK};
	struct ifreq r = {.ifr_name = "lo"};
	struct timeval tv = {.tv_sec = 5};
	int fd = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_NETFILTER);
	int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0), bad;

	if (fd < 0 || bind(fd, (void *)&me, sizeof(me)) != 0 || s < 0 || ioctl(s, SIOCGIFFLAGS, &r) != 0) {
		printf("podos-boot: nat: setup: %s\n", strerror(errno));
		return 1;
	}
	r.ifr_flags |= IFF_UP;
	ioctl(s, SIOCSIFFLAGS, &r);
	close(s);
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	bad = family_check(fd, AF_INET) | family_check(fd, AF_INET6);
	close(fd);
	if (!bad)
		printf("podos-boot: nat: masquerade and redirect rules for IPv4 and IPv6, the redirect works\n");
	return bad;
}

#ifdef NAT_MAIN
int main(void) { return nat_check(); }
#endif
