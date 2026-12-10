# Changelog

## v0.0.7 (in progress)
- lowpan: IPHC encode (encode/3, encode/4) with the same choices as Contiki-NG; extension header NHC and UDP NHC.
- Verified: decode then encode gives the same bytes for all 155 frames in both captures (74 sent by the native BR, 81 by the nodes).
- br_tx: IPv6 packet -> 802.15.4 frame -> slip-radio "!S" command (attributes, session id, sequence number), as the native BR does it.
- Verified: all 74 "!S" commands in both captures rebuilt byte for byte: 11 tests, 47 in total.

## v0.0.6
- icmpv6: ICMPv6 decode (echo, RPL DIS/DIO/DAO/DAO-ACK with options).
- icmpv6: checksum check; uses the last address of the RPL source routing header as the final destination.
- lowpan: UDP NHC decode (all four port forms); the UDP header is rebuilt, so the payload is a whole UDP datagram.
- udp: UDP decode and checksum check.
- New capture test/captures/br_cooja_udp.pcap (sim/br_cooja_udp.csc: stock rpl-udp clients): 128 frames, 54 UDP datagrams, every checksum right.
- 36 tests in total.

## v0.0.5
- lowpan: 6LoWPAN IPHC decode (contexts, multicast, NHC extension headers kept raw).
- Verified on all 27 reference frames: DIO/DAO/DAO-ACK, ping request/reply.

## v0.0.4
- mac154: IEEE 802.15.4 frame decode/encode (2006, no security), {error, malformed} on bad input.
- Verified on all 27 frames in the reference capture.

## v0.0.3
- slip_link: gen_server TCP link to slip-radio (?M on connect, reconnect, owner messages).
- sim/br_cooja.csc: Cooja sim without the C border router.
- Verified against live Cooja: MAC 00:01:00:01:00:01:00:01, RPL DIS frames from node 2.

## v0.0.2
- slip_codec: SLIP framing (encode/decode, split-safe).
- slip_cmd: slip-radio commands (!S, !R, ?M/!M, ?V/!V) decode/encode.
- Tests against the reference capture (br_cooja_ref.pcap): 10 tests.

## v0.0.1
- Initial rebar3 skeleton and reference capture.
