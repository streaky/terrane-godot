# Relay net

`streaky/relay-net` is an engine-independent, one-to-one, polled TCP message transport. It does not know about players, ticks, or any application protocol. Use one accepted connection per peer. The listener and connections own their sockets; dropping them releases the sockets.

Messages are plaintext and peers are not authenticated. Bind to loopback unless remote peers are intended.

Import `listen`, `connect`, `monotonic-ms`, `relay-listener`, and `relay-connection` from `/streaky/relay-net` in a profile permitting `build` and `networking`.

- `listen(address)` binds a numeric IPv4 or bracketed IPv6 address and port. Port `0` asks the OS to assign a port; `listener.address()` returns the bound address. `listener.accept()` returns one ready peer or `none`, without waiting. `listen` returns `none` if the address is invalid or the listener cannot be opened.
- `connect(address)` starts a nonblocking dial. It returns `none` for invalid addresses or immediate setup errors. Call `connection.poll(now-ms)` regularly; `connection.state()` is `connecting`, `open`, or `closed`. An unfinished dial times out after five seconds of host elapsed time, observed on the next poll.
- `send(message, now-ms)` enqueues a UTF-8 message while open or connecting. It returns `false` if the connection is closed, a message exceeds 4,096 UTF-8 bytes, or the send queue is full. A `true` result means locally queued, not acknowledged by the peer. Call `poll(now-ms)` to write ready messages and read incoming messages. `receive()` returns the next complete message or `none`; an empty string is a real message. TCP preserves order; on shutdown, drain completed inbound messages even after the state becomes `closed`.
- The length prefix is a two-byte unsigned big-endian UTF-8 byte count. Oversized headers and invalid UTF-8 close the connection. Each direction buffers at most 64 complete messages in the package and `poll` limits socket operations per direction. A full receive queue pauses reads rather than dropping frames. `close()` immediately releases the socket and discards unsent frames; it does not discard already-complete messages from the receive queue. A reconnect is a new connection and never replays old messages.

Use `monotonic-ms()` for live timestamps or advance a logical millisecond clock in tests. `send` and `poll` use each connection's largest observed timestamp so an earlier timestamp cannot rewind the simulation.

## Link simulation

`connect` and `accept` optionally take `latency-ms`, `jitter-ms`, `bytes-per-second`, and `seed` (defaults `0`, `0`, `0`, `1`). Each endpoint configures its own outbound direction, independently of the opposite direction and of any other peer. Latency and jitter must be 0–60,000 ms; rate must be 0–1,000,000,000 bytes/s; seed must be an unsigned 32-bit value. Invalid settings return `none` without dialing or consuming a waiting peer. Zero rate means unlimited.

The rate serializes each frame, including its prefix, on a virtual link before release. Then the fixed propagation delay plus a deterministic seeded offset in `[-jitter-ms, +jitter-ms]` applies; the combined delay never goes below zero. Frames stay FIFO even if a later frame's sampled delay is shorter. The same successful sends with the same timestamps and settings produce the same eligibility times. A poll can send several eligible frames at once; polling cadence, OS backpressure and network conditions can delay delivery further. The link simulation does not add loss or reorder TCP messages.

## Native boundary

`rust/relay_socket.rs` and the private typed adapters in `src/socket.trn` are the Linux host boundary. They open and configure nonblocking sockets, inspect asynchronous dial completion, translate immediate read/write progress, and expose a host monotonic clock independent of the test clock. Terrane's core TCP stream surface is asynchronous; it does not currently provide owned nonblocking dial/accept plus immediate partial read/write for a synchronous engine callback. Replace the socket adapters when that surface can drive the same poll loop without waiting, copying descriptors, or requiring an executor in the callback. Replace the clock adapter when source can read an unvirtualized monotonic clock.

The frame encoder writes the length prefix and payload into one owned byte buffer, and the receive adapter appends to and clears a reusable buffer across fragment reads. Replace the byte adapters when source can construct, inspect, and refill that layout without redundant buffers or copying accumulated fragments. Queue limits, frame validation/decoding, state transitions, and link scheduling are ordinary Terrane.

Run `terrane test .` from this directory to exercise the live loopback transport.
