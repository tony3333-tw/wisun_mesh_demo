# Changelog

## v0.2.3
- wisun_web_html: topology/1, the routing tree as nested lists: the root (the parent of the one-hop nodes that is not a node itself), children in address order with "1 hop" / "N hops", unreachable nodes under their last parent in grey, nodes that cannot be reached from the root (parent not known yet, parent loops) under "Not connected" with the parent they point to; each node visited once, depth capped at 64.
- Verified: 7 tests (empty, the chain 1 <- 2 <- 3 <- 4 as exact HTML, a branch, an unreachable node, an orphan, a parent loop and a self-parent, escaping); wisun_store 18 tests in total.
- priv/www: topology.yaws (the tree, refreshed every 5 s) and a Topology section in index.yaws, with CSS for the tree lines (root in bold, unreachable nodes grey and struck through, "Not connected" in red); send.yaws now answers "Handed to the mesh for ...", since UDP has no receipt.
- wisun_mqtt_live (wisun_mesh): start/1 and start/3 take rpl_root_server's options, e.g. start(#{default_lifetime => 3}) for 3-minute routes; the start line prints the lifetime in use.
- ROADMAP: two open items, stale retained wisun/node after a wisun_mesh restart (fix: wisun_mqtt marks unknown retained nodes unreachable on start) and "sent" meaning published, not delivered.
- Verified live (sim/br_cooja_udp.csc, start(#{default_lifetime => 3})): the tree root -> 202 -> 203 -> 204; mote 4 moved out of range, about 3 minutes later 204 was struck through, "not reachable", under 203, and "no" in the node table, while 202 and 203 stayed. A browser tab from before the update kept the old page frame until a full reload: an update check is planned (now v0.2.3d).
- wisun_store rewritten in Joe Armstrong's style (v0.2.3c). Records instead of maps: #store_opts{} in include/wisun_store.hrl (host, port, prefix, clientid, username, password, max_rx, storage); start_link/1 still takes a map and turns it into the record, and an unknown key is an error. wisun_store_db: handle/3 takes #store_opts{}; topic/2, decode/1 and write/3 split the work; JSON null becomes undefined.
- wisun_web_html now returns Yaws ehtml terms instead of strings: page/1 (the whole page, with the htmx parts and the send form), status/2, topology/1, nodes/2, rx/2, sent/2. Yaws 2.2.0's ehtml does not escape text or attribute values, so every value from the mesh still goes through escape/1. Each priv/www/*.yaws page is one call returning {ehtml, ...}; index.yaws returns [{html, "<!DOCTYPE html>\n"}, {ehtml, ...}].
- Verified: wisun_web_html_tests compare ehtml terms (15 tests: the chain tree exactly, the page's drop-down with reachable nodes only and escaped, sent/2), opts_test for #store_opts{}; wisun_store 21 tests in total, 0 failures, no warnings.
- Verified live (2026-12-14, sim/br_cooja_udp.csc, start(#{default_lifetime => 3})): the ehtml page rendered status, topology, nodes, messages and the send form. The first root start never became root: dodag_id/1 gave {error, no_root} and the motes printed "Not reachable yet" for 4.5 minutes, because slip_link sends ?M once on connect and the simulation could not answer yet; the page meanwhile showed old Mnesia rows and old retained wisun/node messages. After stop/0 and start/1 with the simulation running, dodag_id/1 gave fd00::201:1:1:1, nodes 2, 3, 4 joined within 56 s (hops 1, 2, 3) and the page showed fresh data. A send to node 4 first went to node 3: the drop-down, built when the page loaded, did not list node 4; after a full reload it did, and wisun/tx carried "to": "fd00::204:4:4:4".
- ROADMAP: open items for ?M sent only once and the drop-down built once (fix in v0.2.3d); the "delivered" item now points to CoAP. New Stage 3b proposal, CoAP between the Contiki-NG motes and the root: v0.2.5 wisun_pcap and a trace, v0.2.6 a CoAP reference run with border-router.native and coap-client, v0.2.7 the wisun_coap codec, v0.2.8 CoAP to MQTT with delivered / timeout. Amiccom's CoAP sample code is noted for wisun_ami_demo, after its real nodes arrive.
- The page keeps itself current (v0.2.3d). wisun_web_html:version/0 is the module's MD5 in hex; page/1 now takes it and puts it in an update check that asks version.yaws every 30 s, sending the message box along (hx-include). update/3 answers: the same version, nothing; a new version and an empty box, the header HX-Refresh: true (htmx reloads the page); a new version while typing, a reload bar. index.yaws sends Cache-Control: no-cache.
- The send form's drop-down fills itself: targets/2 and targets.yaws give the reachable nodes, keeping the chosen one if it is still reachable; htmx asks on load, mouse-over and focus. The select has its own hx-target, so it does not inherit the form's #sent.
- htmx 1.9.12 is served from priv/www/js/htmx.min.js (48101 bytes, SHA-256 449317ad...f4a2a452, the same file as in wisun_ami_demo) instead of jsDelivr; .gitattributes keeps it byte for byte.
- Verified: 18 tests in wisun_web_html_tests (new: targets_test, update_test, version_test; page_test rewritten), wisun_store 24 tests in total, 0 failures, no warnings.
- Verified live (2026-12-22, sim/br_cooja_udp.csc, start(#{default_lifetime => 3})): /js/htmx.min.js served (200, 48101 bytes, application/javascript), Cache-Control: no-cache on /. With mote 4 out of range for 3 minutes the drop-down no longer offered fd00::204:4:4:4, and offered it again once 4 was back, with no reload. version.yaws by curl: the same version gave nothing, an old one gave HX-Refresh: true, an old one with text gave the reload bar. In the browser a changed heading, recompiled into the running node with r3:compile(), reloaded the open tab by itself when the message box was empty, and showed the reload bar while the box still held the last message; changed back, the version returned to 826ba5ff..., the same value as before.
- Found in the same run (ROADMAP open items): the first root start again got no answer to ?M; Mosquitto closed wisun_store's connection twice for keepalive (emqtt pings only after a tick with no bytes sent, which can leave more than 90 s of silence); "online (since ...)" shows when wisun_store last received the retained status, not when wisun_mesh came online; the message box keeps its text after a send.

## v0.2.2
- Decided: Yaws runs inside wisun_store's node (embedded, yaws:start_embedded/4, no yaws.conf); the .yaws pages read Mnesia locally. Yaws is the user's own build of tag yaws-2.2.0 (rebar3, with the pc plugin moved from v1.11.0 to v1.15.0 so it builds on OTP 27).
- wisun_web_html: the page's HTML as pure functions (status/2, nodes/2, rx/2, ago/2, escape/1); every value from the mesh is escaped.
- wisun_store: registered as wisun_store; send/2 publishes {"to", "text"} on wisun/tx (errors: empty, not_connected); tx_json/2.
- Verified: 6 tests (escaping incl. UTF-8, ago, status, node table, message table, wisun/tx JSON); wisun_store 11 tests in total.
- wisun_web: start/0,1 finds the user's Yaws build (default ~/ddyw/yw27343/_build/default/lib/yaws/ebin, or yaws_ebin in config/sys.config) and starts Yaws embedded on port 18000 (web_port), serving priv/www, logs in yaws_logs/; stop/0. Without Yaws, {error, {no_yaws, Path}} and the store runs on.
- priv/www: index.yaws (htmx 1.9.12 from jsDelivr, status, nodes, send form with the reachable nodes, latest messages), status.yaws, nodes.yaws, rx.yaws (refreshed every 5 s), send.yaws (calls wisun_store:send/2).
- wisun_store_live: start/0 also starts the web page; stop/0 stops both.
- Verified live (sim/br_cooja_udp.csc, wisun_mqtt_live, wisun_store_live on wisun_store@ada): Yaws on 0.0.0.0:18000; the page showed status, nodes and messages and refreshed by itself; a message sent from the page reached node 4 ("Received response 'hi from xxx444'").

## v0.2.1
- wisun_mqtt: the default MQTT prefix is now wisun (wisun/node, wisun/rx, wisun/tx, wisun/status), so wisun_mesh and lora_mesh (mesh/) can share one broker; comments in wisun_mqtt, wisun_mqtt_live, node_registry and the tests follow. The v0.2.0 live run used mesh/.
- wisun_store (new app, wisun_store/ next to wisun_mesh/): subscribes to wisun/# and keeps it in Mnesia on its own named Erlang node; talks to wisun_mesh only through the broker. Records in include/wisun_store.hrl (for the .yaws pages later): wisun_node (one row per node), wisun_rx (ordered_set, one row per message, key {Microseconds, Unique}, the oldest deleted beyond 15 000 in total), wisun_status. wisun_store_db (init/1 for disc_copies or ram_copies, handle/3, nodes/0, rx/1 newest first, rx_count/0, status/0), wisun_store (gen_server, emqtt), wisun_store_live (start/0, nodes/0, rx/1, count/0, stop/0). Same emqtt pins, rebar.config.script, .tool-versions and rebar.lock as wisun_mesh.
- Verified: wisun_store's 5 tests with ram_copies (node rows, rx rows, trimming at a limit of 5, status, ignored topics and bad JSON); wisun_mesh's 99 tests unchanged.
- Verified live (sim/br_cooja_udp.csc, wisun_mqtt_live in one shell, wisun_store_live on wisun_store@ada in another, Mosquitto): wisun_store started 4 minutes after wisun_mesh and had all 3 nodes at once from the retained wisun/node (hops 1, 2, 3); rx/1 newest first from all three; after stop/0 and a new shell, count/0 gave 178 right after start/0, loaded from mnesia_data/.

## v0.2.0
- rpl_root: routes/1 (target -> {parent, expiry}).
- rpl_root_server: subscribe/1; the subscriber gets {rpl_root, Pid, {route, Target, Parent}} for each DAO (new route, new parent or refresh) and {rpl_root, Pid, {gone, Target}} for each expiry or No-Path DAO; a subscriber that dies is dropped.
- node_registry: the nodes as pure functions (new/1, route/4, gone/3, get/2, addrs/2, hops/2, to_map/2, to_json/2): first_seen, last_heard, reachable, hops along reachable parents; JSON for mesh/node/<addr> with the OTP 27 json module.
- Verified: registry (hops 1/2/3, refresh, parent change, gone and back, JSON), routes/1, and with a fake radio route events for 2 DAOs, a refresh, a No-Path DAO and a 2 s expiry: 8 tests, 93 in total.
- wisun_mqtt: MQTT connector (emqtt), in the style of lora_mesh_connector_mqtt: route events -> node_registry -> mesh/node/<addr> (retained); UDP to the root on port 5678 -> mesh/rx/<addr>; mesh/tx JSON -> udp_send down a source route; mesh/status retained with a last will; reconnects every 5 s.
- rpl_root_server: dodag_id/1.
- rebar.config: emqtt 1.16.1 from git, gun 2.1.0 and cowlib 2.13.0 pinned; rebar.config.script builds emqtt without QUIC (both as in lora_mesh); rebar.lock committed.
- Verified: mesh/tx parsing (text, base64 data, ports, 6 error cases) and mesh/rx JSON (text, UTF-8, binary as base64); with a fake radio and no broker, node 2 enters the registry, a mesh/tx reaches node 2 as UDP, uplink is dropped and logged: 6 tests, 99 in total.
- wisun_mqtt_live: start/0, nodes/0, stop/0: the root and wisun_mqtt for a live run, unlinked from the shell.
- Verified live in Cooja (sim/br_cooja_udp.csc) with Mosquitto 2.0.11: mesh/status online; mesh/node for nodes 2, 3, 4 with hops 1, 2, 3; mesh/rx "hello N" from all three; mesh/tx to nodes 3 and 4 printed "Received response 'hi from MQTT'" on the motes; stop/0 set mesh/status offline.

## v0.1.2
- rpl_root: route lifetimes. new/2 (default_lifetime, lifetime_unit in the DIO config; defaults 30 * 60 s), handle/3 with the time, expire/2; a route lasts lifetime * unit from its last DAO, 0xff never expires, as in Contiki-NG's rpl_process_dao.
- rpl_root_server: removes expired routes every 10 s; options default_lifetime, lifetime_unit, expire_check_ms.
- Verified: with a fake clock, expiry at exactly 30 * 60 s, refresh, infinite and partial expiry; without options the DIO is unchanged (captures still match); with a fake radio, a 1 s route is gone about 1 s later: 6 tests, 79 in total.
- rpl_root: restart recovery. listen/1, dis_packet/1, start/1: while listening the root ignores DIS and notes the newest version of its DODAG in the nodes' DIOs; start/1 moves to the next version if the nodes are on ours or a newer one (a global repair), and keeps the version otherwise. lollipop_inc/1, lollipop_greater/2 as in Contiki-NG.
- rpl_root_server: on the MAC, a multicast DIS, then startup_ms (10 s) of listening before the first DIO.
- Verified: lollipop wrap (255 -> 0), version rules, an unchanged DIO for a new network; with a fake radio, a node DIO with version 240 during the window gives a first root DIO with version 241: 6 tests, 85 in total.
- rpl_root_live: watch/0 (and watch/4): a root with a 3-minute route lifetime that prints the parent table each time it changes, for 480 s; run/0 comment explains the restart check.
- Verified live in Cooja (sim/br_cooja.csc): run/0 twice in the same simulation, the second root moved to a new version and all 3 nodes were back in 31 s (first start: 52 s); with watch/0, mote 4 moved out of range of mote 3 kept running but its route was gone at 04:00, 3 minutes after its last DAO at 00:53, while nodes 2 and 3 stayed.

## v0.1.1
- udp: encode/5 (datagram with its checksum to the final destination).
- Verified: all 54 captured uplink datagrams re-encode byte for byte; a root -> node 4 reply decodes back with a correct checksum: 3 tests, 69 in total.
- br_udp: UDP port registry as pure functions (new/0, open/3, close/2, owner/2, ports/2, down/2) and rx/3: UDP to the root's address on an open port, with a right checksum, goes to the port's owner; anything else is dropped.
- rpl_root_server: udp_open/2, udp_close/2, udp_send/5 (downlink by source route); a port closes when its owner dies.
- Verified: all 54 captured "hello N" datagrams reach the owner of 5678; with a fake radio, an uplink datagram reaches its owner, one to a closed port is dropped, and a reply to node 4 goes out to node 2 with a source route ending at node 4: 4 tests, 73 in total.
- rpl_udp_live: run/0, an echo server on UDP 5678 like Contiki-NG's udp-server, for sim/br_cooja_udp.csc.
- Verified live in Cooja: 15 "hello N" from nodes 2, 3, 4 echoed back down source routes; every one printed "Received response" on its node, and the nodes' Rx counts (7, 5, 3) match the echoes sent.

## v0.1.0
- icmpv6: encode/1, encode/3 (echo, DIS, DIO, DAO, DAO-ACK, all RPL options; checksum to the final destination).
- rpl_srh: RPL source routing header encode/1 and hops/2, with the same choices as Contiki-NG's insert_srh_header().
- Verified: the root DIO and the DAO-ACKs to nodes 2, 3, 4 built from scratch match the native BR; all 101 ICMPv6 messages and 65 routing headers in both captures re-encode byte for byte: 6 tests, 54 in total.
- rpl_root: RPL root as pure functions (new/1, dio_packet/1, handle/2, route/2): DAO -> parent table + DAO-ACK by source route, No-Path DAO, multicast DIS -> reset_trickle, unicast DIS -> DIO.
- Verified: fed the captured DAOs, rpl_root returns exactly the captured DAO-ACKs, and its DIO equals the captured root DIOs, on both captures: 7 tests, 61 in total.
- trickle: RFC 6206 timer as pure functions (new/2, interval/1, fire_at/2, next/1, reset/1); Imin 2^12 ms, 8 doublings, like Contiki-NG's RPL defaults.
- rpl_root_server: gen_server that runs br_radio + rpl_root + trickle: asks the MAC, sends DIOs on the trickle timer, answers DIS and DAO, parents/1, ping/2,3 by source route.
- rpl_root_live: run/0 for the Cooja check: waits for nodes 2, 3, 4 in the parent table, then pings node 4.
- Verified offline: a fake slip-radio over TCP sees the MAC request, the DIO, the DAO-ACK and the echo request; the echo reply comes back with a correct checksum. 5 tests, 66 in total 0 failures.

## v0.0.7 
- lowpan: IPHC encode (encode/3, encode/4) with the same choices as Contiki-NG; extension header NHC and UDP NHC.
- Verified: decode then encode gives the same bytes for all 155 frames in both captures (74 sent by the native BR, 81 by the nodes).
- br_tx: IPv6 packet -> 802.15.4 frame -> slip-radio "!S" command (attributes, session id, sequence number), as the native BR does it.
- Verified: all 74 "!S" commands in both captures rebuilt byte for byte: 11 tests, 47 in total.
- br_radio: gen_server on slip_link; send/2 waits for the matching "!R"; received frames come to the owner decoded. Tested against a fake radio: 48 tests in total.
- br_radio_live:ping/0: live check in Cooja (sim/br_cooja.csc): link-local echo request to node 2, radio status 0 (1 transmission), echo reply received with a correct checksum.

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
