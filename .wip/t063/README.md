# T-063 work in progress

Console logs of agent-box under uml-linux (ptrace) and uml-smp-linux of podos-20261209-1fe6766 on a cloud container, docker masked, containerd and dockerd started by hand.

* The lines 'epollctl add err fd 1/3/8, Operation not permitted' name fd 1, the console of the test driver: a regular file or a non-pipe console gives this error (T-055). They may not be the cause of the hang.
* Next: run with a pipe console, start containerd and dockerd --debug by hand, find the blocking step; run moby check-config.sh against uml-smp-config.
