- Recheck header and payload lengths on the buffering pass, and publish a ring range only after both copies succeed. A failed copy overlapping an older range must leave no partially overwritten bytes available to send.
- Track the furthest advertised right edge and clip both the socket write and the buffered copy. Tests must cover both handshake directions, an unscaled SYN window, a smaller later advertisement, sequence wrap, and an ACK without payload.
- Keep the FIN position until the socket accepts the preceding bytes. A server must receive the exact payload followed by EOF once, including when the last write completes on `EPOLLOUT` without another guest packet.
- Reject incomparable sequence numbers before calculating the overlap. Boundary cases in both directions must leave the socket stream and receive sequence unchanged.
- Discard each released slot with `MADV_DONTNEED`. Sparse writes across successive owners must leave no resident payload pages after release. This costs one syscall per occupied slot released and page faults on reuse.
- The missing-0012 finding is wrong for this source. Its zero-window retry credit is present, and 0014 still checks that counter before resetting. With both ACK flags set, a guest answering each probe must stay connected beyond the retry limit, while an unresponsive guest must still time out.

The diff was reviewed from the supplied text. It has not been applied, compiled, or tested.

=== FILE: fix-passt.diff ===
diff --git a/tcp_conn.h b/tcp_conn.h
--- a/tcp_conn.h
+++ b/tcp_conn.h
@@ -38,6 +38,10 @@
  * @seq_init_from_tap:	Guest sequence base for bytes acknowledged by the peer
  * @seq_max_from_tap:	End of the last data the guest sent, taken or not
  * @seq_asked:		Missing data that we last asked the guest for
+ * @wnd_end:		Furthest advertised right edge, relative to ISN+1 before SYN-ACK
+ * @fin_seq:		Sequence occupied by a pending FIN
+ * @fin_pending:	Waiting for data before fin_seq
+ * @peer_ws:		Guest included a valid window scale option
  * @ooo:		Slot for data that waits (tcp_ooo.c), or zero
  */
 struct tcp_tap_conn {
@@ -124,7 +128,11 @@ struct tcp_tap_conn {
 	uint32_t	seq_init_from_tap;
 	uint32_t	seq_max_from_tap;
 	uint32_t	seq_asked;
+	uint32_t	wnd_end;
+	uint32_t	fin_seq;
 
+	bool		fin_pending;
+	bool		peer_ws;
 	uint8_t		ooo;
 };
 
diff --git a/tcp.c b/tcp.c
--- a/tcp.c
+++ b/tcp.c
@@ -962,9 +962,10 @@
  * @seq:	Sequence number
  */
 static void tcp_fill_header(struct tcphdr *th,
-			    const struct tcp_tap_conn *conn, uint32_t seq)
+			    struct tcp_tap_conn *conn, uint32_t seq)
 {
 	const struct flowside *tapside = TAPFLOW(conn);
+	uint32_t wnd, end;
 
 	th->source = htons(tapside->oport);
 	th->dest = htons(tapside->eport);
@@ -972,11 +973,16 @@
 	th->ack_seq = htonl(conn->seq_ack_to_tap);
 	if (conn->events & ESTABLISHED)	{
 		th->window = htons(conn->wnd_to_tap);
+		wnd = (uint32_t)conn->wnd_to_tap <<
+		      (conn->peer_ws ? conn->ws_to_tap : 0);
 	} else {
-		unsigned wnd = conn->wnd_to_tap << conn->ws_to_tap;
-
-		th->window = htons(MIN(wnd, USHRT_MAX));
+		wnd = MIN((uint32_t)conn->wnd_to_tap << conn->ws_to_tap,
+			  USHRT_MAX);
+		th->window = htons(wnd);
 	}
+	end = conn->seq_ack_to_tap + wnd;
+	if ((int32_t)(end - conn->wnd_end) > 0)
+		conn->wnd_end = end;
 }
 
 /**
@@ -1630,7 +1636,8 @@
 {
 	int ws = tcp_opt_get(opts, optlen, OPT_WS, NULL, NULL);
 
-	if (ws >= 0 && ws <= TCP_WS_MAX)
+	conn->peer_ws = ws >= 0 && ws <= TCP_WS_MAX;
+	if (conn->peer_ws)
 		conn->ws_from_tap = ws;
 	else
 		conn->ws_from_tap = 0;
@@ -1928,6 +1935,7 @@
 	conn->seq_init_from_tap = ntohl(th->seq);
 	conn->seq_from_tap = conn->seq_init_from_tap + 1;
 	conn->seq_max_from_tap = conn->seq_from_tap;
+	conn->wnd_end = conn->seq_from_tap;
 	conn->seq_asked = conn->seq_init_from_tap - 1;
 	conn->seq_ack_to_tap = conn->seq_from_tap;
 
@@ -2081,6 +2089,41 @@
 		tcp_timer_ctl(c, conn, now);
 }
 
+/* Both passes use the credit available when the batch arrived. */
+static size_t tcp_payload_in_window(const struct tcp_tap_conn *conn,
+				    uint32_t edge, uint32_t seq, size_t len)
+{
+	int32_t room;
+
+	if (conn->fin_pending)
+		edge = conn->fin_seq;
+	room = edge - seq;
+	return room > 0 ? MIN(len, (size_t)room) : 0;
+}
+
+static int tcp_finish_fin(const struct ctx *c, struct tcp_tap_conn *conn,
+			  const struct timespec *now)
+{
+	struct tcp_info tinfo;
+	socklen_t sl = sizeof(tinfo);
+
+	conn->fin_pending = false;
+	conn->seq_from_tap++;
+	conn_event(c, conn, TAP_FIN_RCVD, now);
+	if (shutdown(conn->sock, SHUT_WR) < 0) {
+		flow_warn_perror_ratelimit(conn, now, "shutdown() failed");
+		return -1;
+	}
+	conn_event(c, conn, SOCK_FIN_SENT, now);
+	if (tcp_send_flag(c, conn, ACK, now))
+		return -1;
+
+	/* A migrated socket may have missed the peer's FIN. */
+	if ((conn->events & SOCK_FIN_RCVD) &&
+	    !getsockopt(conn->sock, SOL_TCP, TCP_INFO, &tinfo, &sl) &&
+	    tinfo.tcpi_state == TCP_ESTABLISHED)
+		return -1;
+	return 0;
+}
+
 /**
  * tcp_keep_from_tap() - Keep data from tap that the socket didn't get
  * @conn:	Connection pointer
@@ -2087,10 +2130,12 @@
  * @p:		Pool of TCP packets, with TCP headers
  * @idx:	Index of first data packet in pool
+ * @edge:	Advertised right edge on entry to the batch
  * @now:	Current timestamp
  */
 static void tcp_keep_from_tap(struct tcp_tap_conn *conn, const struct pool *p,
-			      int idx, const struct timespec *now)
+			      int idx, uint32_t edge,
+			      const struct timespec *now)
 {
 	int i;
 
@@ -2098,20 +2143,25 @@
 		struct tcphdr th_storage;
 		const struct tcphdr *th;
 		struct iov_tail data;
-		size_t len;
+		uint32_t seq;
+		ssize_t len;
 
-		/* tcp_data_from_tap() checked all of these */
 		if (!packet_get(p, i, &data) ||
 		    !(th = IOV_PEEK_HEADER(&data, th_storage)))
-			return;
+			continue;
 
-		len = iov_tail_size(&data) - th->doff * 4UL;
-		if (!len || SEQ_LE(ntohl(th->seq) + len, conn->seq_from_tap))
+		len = tcp_packet_data_len(th, iov_tail_size(&data));
+		if (len <= 0 || th->rst)
+			continue;
+		seq = ntohl(th->seq);
+		if (!SEQ_GE(seq, conn->seq_from_tap) &&
+		    !SEQ_LT(seq, conn->seq_from_tap))
 			continue;
 
+		len = tcp_payload_in_window(conn, edge, seq, len);
 		iov_drop_header(&data, th->doff * 4UL);
-		tcp_ooo_add(conn, ntohl(th->seq), &data, len, now);
+		if (len)
+			tcp_ooo_add(conn, seq, &data, len, now);
 	}
 }
 
@@ -2129,8 +2179,9 @@
 			     const struct pool *p, int idx,
 			     const struct timespec *now)
 {
-	uint32_t fin_seq = 0, prev_from_tap = conn->seq_from_tap;
-	int i, iov_i, ack = 0, fin = 0, retr = 0, keep = -1;
+	uint32_t edge = conn->wnd_end, prev_from_tap = conn->seq_from_tap;
+	int i, iov_i, ack = 0, retr = 0, keep = -1;
+	bool fin;
 	bool again = false;
 	uint16_t max_ack_seq_wnd = conn->wnd_from_tap;
 	uint32_t max_ack_seq = conn->seq_ack_from_tap;
@@ -2152,7 +2203,7 @@
 		struct tcphdr th_storage;
 		const struct tcphdr *th;
 		struct iov_tail data;
-		size_t off, size;
+		size_t off, size, payload;
 		int count;
 
 		if (!packet_get(p, i, &data))
@@ -2178,7 +2229,12 @@
 		iov_drop_header(&data, off);
 
 		seq = ntohl(th->seq);
-		if (SEQ_LT(seq, conn->seq_from_tap) && len <= 1) {
+		if (!SEQ_GE(seq, conn->seq_from_tap) &&
+		    !SEQ_LT(seq, conn->seq_from_tap))
+			continue;
+
+		if (SEQ_LT(seq, conn->seq_from_tap) && len <= 1 &&
+		    !th->fin) {
 			flow_trace(conn,
 				   "keep-alive sequence: %u, previous: %u",
 				   seq, conn->seq_from_tap);
@@ -2193,7 +2249,7 @@
 				       &((int){ 1 }), sizeof(int)))
 				flow_trace(conn, "failed to set SO_KEEPALIVE");
 
-			if (packet_next(p, i) == p->count) {
+			if (i == idx && packet_next(p, i) == p->count) {
 				tcp_tap_window_update(c, conn,
 						      ntohs(th->window), now);
 				return packet_next(p, i) - i;
@@ -2225,15 +2281,26 @@
 			}
 		}
 
-		if (th->fin) {
-			fin = 1;
-			fin_seq = seq + len;
+		payload = len;
+		len = tcp_payload_in_window(conn, edge, seq, payload);
+		if (len != payload)
+			again = true;
+
+		if (th->fin && !conn->fin_pending) {
+			uint32_t end = seq + payload;
+
+			if (len == payload && (int32_t)(edge - end) > 0 &&
+			    SEQ_GE(end, conn->seq_max_from_tap)) {
+				conn->fin_seq = end;
+				conn->fin_pending = true;
+				conn->seq_max_from_tap = end + 1;
+			} else {
+				again = true;
+			}
 		}
 
-		if (SEQ_GT(seq + len + th->fin, conn->seq_max_from_tap))
-			conn->seq_max_from_tap = seq + len + th->fin;
-
 		if (!len)
 			continue;
+		if (SEQ_GT(seq + len, conn->seq_max_from_tap))
+			conn->seq_max_from_tap = seq + len;
 
 		/* Use data from this buffer only in these two cases:
 		 *
@@ -2266,16 +2333,22 @@
 				keep = i;
 			continue;
 		}
+		if (!SEQ_GE(seq_from_tap, seq))
+			continue;
 		seq_offset = seq_from_tap - seq;
+		if (seq_offset >= len)
+			continue;
 
 		iov_drop_header(&data, seq_offset);
 		size = len - seq_offset;
 		count = iov_tail_clone(&tcp_iov[iov_i], UIO_MAXIOV - iov_i,
 				       &data);
 		if (count < 0)
-			break;
+			continue;
+		if (len != payload)
+			count = iov_truncate(&tcp_iov[iov_i], count, size);
 		seq_from_tap += size;
 		iov_i += count;
 
 		if (keep == i)
@@ -2348,7 +2421,7 @@
 	tcp_ooo_trim(conn);
 
 	if (SEQ_GT(conn->seq_max_from_tap, conn->seq_from_tap)) {
-		tcp_keep_from_tap(conn, p, idx, now);
+		tcp_keep_from_tap(conn, p, idx, edge, now);
 
 		if (!(conn->flags & SOCK_FULL)) {
 			int ret = tcp_ooo_send(conn);
@@ -2360,7 +2433,7 @@
 		}
 	}
 
-	fin = fin && fin_seq == conn->seq_from_tap;
+	fin = conn->fin_pending && conn->fin_seq == conn->seq_from_tap;
 
 	if (SEQ_GT(conn->seq_max_from_tap, conn->seq_from_tap + fin)) {
 		int ret = 0;
@@ -2383,9 +2456,8 @@
 		conn_event(c, conn, TAP_FIN_ACKED, now);
 
 	if (fin) {
-		conn->seq_from_tap++;
-
-		conn_event(c, conn, TAP_FIN_RCVD, now);
+		if (tcp_finish_fin(c, conn, now))
+			return -1;
 	} else {
 		/* The guest sends old data again when our ACK got lost. We have
 		 * recorded that ACK as sent, so nothing is due: without a new
@@ -2430,6 +2502,7 @@
 	conn->seq_init_from_tap = ntohl(th->seq) + 1;
 	conn->seq_from_tap = conn->seq_init_from_tap;
 	conn->seq_max_from_tap = conn->seq_from_tap;
+	conn->wnd_end += conn->seq_from_tap;
 	conn->seq_asked = conn->seq_init_from_tap - 1;
 	conn->seq_ack_to_tap = conn->seq_from_tap;
 
@@ -2732,35 +2805,7 @@
 	if (conn->seq_ack_to_tap != conn->seq_from_tap)
 		ack_due = 1;
 
-	if ((conn->events & TAP_FIN_RCVD) && !(conn->events & SOCK_FIN_SENT)) {
-		socklen_t sl;
-		struct tcp_info tinfo;
-
-		if (shutdown(conn->sock, SHUT_WR) < 0) {
-			flow_warn_perror_ratelimit(conn, now,
-						   "shutdown() failed");
-			goto reset;
-		}
-
-		conn_event(c, conn, SOCK_FIN_SENT, now);
-		if (tcp_send_flag(c, conn, ACK, now))
-			goto reset;
-
-		ack_due = 0;
-
-		/* If we received a FIN, but the socket is in TCP_ESTABLISHED
-		 * state, it must be a migrated socket. The kernel saw the FIN
-		 * on the source socket, but not on the target socket.
-		 *
-		 * Approximate the effect of that FIN: as we're sending a FIN
-		 * out ourselves, the socket is now in a state equivalent to
-		 * LAST_ACK. Now that we sent the FIN out, close it with a RST.
-		 */
-		sl = sizeof(tinfo);
-		getsockopt(conn->sock, SOL_TCP, TCP_INFO, &tinfo, &sl);
-		if (tinfo.tcpi_state == TCP_ESTABLISHED &&
-		    conn->events & SOCK_FIN_RCVD)
-			goto reset;
-	}
-
 	if (ack_due)
 		conn_flag(c, conn, ACK_TO_TAP_DUE, now);
 
@@ -3069,6 +3114,12 @@
 				return;
 			}
 
+			if (conn->fin_pending &&
+			    conn->fin_seq == conn->seq_from_tap) {
+				if (tcp_finish_fin(c, conn, now))
+					tcp_rst(c, conn, now);
+				return;
+			}
 			if (!ret && conn->seq_asked != conn->seq_from_tap &&
 			    SEQ_GT(conn->seq_max_from_tap, conn->seq_from_tap))
 				ret = tcp_ask_again(c, conn, now);
@@ -4138,6 +4189,9 @@
 	conn->seq_asked			= conn->seq_from_tap - 1;
 	conn->seq_ack_to_tap		= ntohl(t.seq_ack_to_tap);
 	conn->seq_init_from_tap		= ntohl(t.seq_init_from_tap);
+	conn->wnd_end			= conn->seq_from_tap;
+	conn->peer_ws			= t.ws_from_tap ||
+					  t.seq_dup_ack_approx == 1;
 
 	if ((rc = tcp_flow_repair_socket(c, conn))) {
 		flow_err(flow, "Can't set up socket: %s, drop", strerror_(-rc));
diff --git a/tcp.c b/tcp.c
--- a/tcp.c
+++ b/tcp.c
@@ -3898,6 +3898,7 @@
 		.sndbuf			= htonl(conn->sndbuf),
 
 		.flags			= conn->flags,
+		.seq_dup_ack_approx	= conn->peer_ws,
 
 		.wnd_from_tap		= htons(conn->wnd_from_tap),
 		.wnd_to_tap		= htons(conn->wnd_to_tap),
diff --git a/tcp_ooo.c b/tcp_ooo.c
--- a/tcp_ooo.c
+++ b/tcp_ooo.c
@@ -35,7 +35,6 @@
 #define TCP_OOO_SLOTS		16
 #define TCP_OOO_SIZE		(4U << 20)	/* a power of two */
 #define TCP_OOO_RANGES		32
-#define TCP_OOO_KEEP		(256U << 10)	/* bytes of memory, for a slot */
 
 static_assert(TCP_OOO_SIZE < MAX_WINDOW && !(TCP_OOO_SIZE & (TCP_OOO_SIZE - 1)),
 	      "Bad size of a slot for out-of-order data");
@@ -49,14 +48,12 @@
  * @conn:	Connection that has this slot, or NULL
  * @since:	Time of the last write, seconds
  * @n:		Number of ranges
- * @touched:	Bytes written since we gave the memory back
  * @r:		Ranges of sequence numbers, in order, with gaps between them
  */
 static struct tcp_ooo {
 	struct tcp_tap_conn *conn;
 	time_t since;
 	unsigned n;
-	uint32_t touched;
 	struct {
 		uint32_t from, to;
 	} r[TCP_OOO_RANGES];
@@ -80,11 +77,7 @@
 		return;
 
 	o = &tcp_ooo[conn->ooo - 1];
-	if (o->touched > TCP_OOO_KEEP) {
-		madvise(tcp_ooo_buf[conn->ooo - 1], TCP_OOO_SIZE,
-			MADV_DONTNEED);
-		o->touched = 0;
-	}
+	madvise(tcp_ooo_buf[conn->ooo - 1], TCP_OOO_SIZE, MADV_DONTNEED);
 	o->n = 0;
 	o->conn = NULL;
 	conn->ooo = 0;
@@ -190,9 +183,20 @@
 	for (b = a; b < o->n && SEQ_LE(o->r[b].from, to); b++)
 		;
 
+	if (a == b && o->n == TCP_OOO_RANGES)
+		return;
+
+	off = seq % TCP_OOO_SIZE;
+	first = MIN(len, TCP_OOO_SIZE - off);
+	if (iov_to_buf(data->iov, data->cnt, data->off + skip, buf + off,
+		       first) != first ||
+	    (len > first && iov_to_buf(data->iov, data->cnt,
+				       data->off + skip + first, buf,
+				       len - first) != len - first)) {
+		/* The partial write might overlap a published range. */
+		tcp_ooo_drop(conn);
+		return;
+	}
 	if (a == b) {
-		if (o->n == TCP_OOO_RANGES)
-			return;
 		memmove(&o->r[a + 1], &o->r[a], (o->n - a) * sizeof(o->r[0]));
 		o->r[a].from = seq;
 		o->r[a].to = to;
@@ -204,14 +208,6 @@
 		memmove(&o->r[a + 1], &o->r[b], (o->n - b) * sizeof(o->r[0]));
 		o->n -= b - a - 1;
 	}
-
-	off = seq % TCP_OOO_SIZE;
-	first = MIN(len, TCP_OOO_SIZE - off);
-	iov_to_buf(data->iov, data->cnt, data->off + skip, buf + off, first);
-	if (len > first)
-		iov_to_buf(data->iov, data->cnt, data->off + skip + first, buf,
-			   len - first);
-	o->touched = MIN(o->touched + len, TCP_OOO_SIZE);
 }
 
 /**
=== END FILE ===