# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.2.3 ✅ (tag `v0.2.3`): topology view in the page, `wisun_store` in Joe Armstrong's style, and a page that keeps itself current**

| Part | State |
|---|---|
| v0.2.3a: `wisun_web_html:topology/1` (the routing tree: root, children in address order, unreachable in grey, "Not connected" for orphans and loops) | ✅ 7 tests: empty, the chain 1 ← 2 ← 3 ← 4 (exact HTML), branch, unreachable, orphan, loop, escaping |
| v0.2.3b: `topology.yaws` + a Topology section in `index.yaws`; send result "Handed to the mesh for …"; `wisun_mqtt_live:start/1` with root options | ✅ live run passed |
| Live run (2026-12-12, `sim/br_cooja_udp.csc`, `wisun_mqtt_live:start(#{default_lifetime => 3})`) | ✅ Topology showed root → 202 (1 hop) → 203 (2 hops) → 204 (3 hops); mote 4 moved out of range: about 3 minutes later 204 was struck through, "not reachable", still under 203, and "no" in the node table, while 202 and 203 stayed |
| v0.2.3c: `wisun_store` rewritten in Joe Armstrong's style: records instead of maps (`#store_opts{}` in `wisun_store.hrl`), the page as Yaws `{ehtml, …}` terms (`wisun_web_html`), each `.yaws` page one call | ✅ 15 tests in `wisun_web_html_tests`, 21 in `wisun_store`, 0 failures, no warnings |
| Live run (2026-12-14, `sim/br_cooja_udp.csc`, `start(#{default_lifetime => 3})`) | ✅ The ehtml page showed status, topology root → 202 → 203 → 204, nodes, messages and the send form; a message to `fd00::204:4:4:4` went out on `wisun/tx`. Two problems found, both in the ROADMAP's open items: the first root start got no answer to `?M` (sent once, before the simulation could answer), and the drop-down lacked node 4 until a full reload |
| v0.2.3d: update check (`version.yaws` every 30 s: the page reloads by itself when the message box is empty, a reload bar while typing), `Cache-Control: no-cache` on `index.yaws`, a drop-down that fills itself from `targets.yaws` (on load, mouse-over and focus), htmx 1.9.12 served from `priv/www/js` instead of a CDN | ✅ 18 tests in `wisun_web_html_tests`, 24 in `wisun_store`, 0 failures, no warnings |
| Live run (2026-12-22, `sim/br_cooja_udp.csc`, `start(#{default_lifetime => 3})`) | ✅ `/js/htmx.min.js` served (200, 48101 bytes, same file as `wisun_ami_demo`), `Cache-Control: no-cache` on `/`; mote 4 out of range: after 3 minutes the drop-down no longer offered 204, back in range it did again, with no reload; a changed `wisun_web_html` (recompiled in the running node) reloaded the open tab by itself when the message box was empty and showed the reload bar while it held text; changed back, the version returned to the same value |

Yaws: your own build at `~/ddyw/yw27343` (tag `yaws-2.2.0`, built with `rebar3`; its `rebar.config` needs the `pc` plugin at v1.15.0 instead of v1.11.0 to build on OTP 27).

Done before: **v0.2.2 ✅** (tag `v0.2.2`): web page on :18000, Yaws inside `wisun_store`'s node; live, it refreshed by itself and a message sent from it reached node 4. **v0.2.1 ✅** (tag `v0.2.1`): prefix `wisun/`; `wisun_store` keeps nodes and messages in Mnesia on disk, across a restart. **v0.2.0 ✅** (tag `v0.2.0`): node registry + MQTT; live with Cooja and Mosquitto, nodes with hops 1, 2, 3, `hello N` received, sends answered on the motes. **v0.1.2 ✅** (tag `v0.1.2`): root hardening; live, nodes back 31 s after a root restart, and a node out of range left the table 3 minutes after its last DAO. **v0.1.1 ✅** (tag `v0.1.1`): UDP both ways. **v0.1.0 ✅** (tag `v0.1.0`): Erlang is the RPL root.

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)
- Erlang RPL root in Cooja, replacing `border-router.native`: DIOs on trickle, DAO → parent table, DAO-ACK and ping by source route
- UDP at the root: an Erlang process opens a port and gets the datagrams sent to it; `udp_send` replies down a source route; live echo to stock `rpl-udp` clients (`rpl_udp_live:run().`)
- Routes expire when a node stops refreshing its DAO; live, a node moved out of range left the table 3 minutes after its last DAO
- After a restart the root asks first (multicast DIS), listens 10 s, and moves to a new DODAG version if the nodes still hold the old one; live, all 3 nodes were back in 31 s
- MQTT, as in `lora_mesh` but under `wisun/`: `wisun/node/<addr>` (retained, with hops), `wisun/rx/<addr>`, `wisun/tx` and `wisun/status`; live with Cooja and Mosquitto (`wisun_mqtt_live:start().`)
- `wisun_store`, a separate app: `wisun/#` → Mnesia (`disc_copies`) on its own named node; live, it keeps nodes and messages across a restart (`wisun_store_live:start().`)
- Web page on http://localhost:18000 (Yaws embedded in `wisun_store`'s node, pages as `{ehtml, …}` terms, htmx from a local copy): status, topology tree, nodes, latest messages every 5 s, and a send form that reaches the motes through `wisun/tx`; its drop-down follows the mesh, and an open tab reloads itself when the page's code changes
- 99 offline tests in `wisun_mesh` and 24 in `wisun_store`, 0 failures

## How to check

```bash
cd wisun_store && rebar3 eunit && cd ..   # wisun_store's offline tests
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
                                   # (start the simulation first: the root asks ?M only once)
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
1> rpl_udp_live:run().             # with sim/br_cooja_udp.csc: echo each "hello N"
1> rpl_root_live:watch().          # 3-minute routes; prints the table when it changes
1> wisun_mqtt_live:start().        # with sim/br_cooja_udp.csc and Mosquitto: MQTT
1> wisun_mqtt_live:start(#{default_lifetime => 3}).   # same, 3-minute routes
```

```bash
cd wisun_store
rebar3 shell --sname wisun_store   # a named node: Mnesia on disk in mnesia_data/
1> wisun_store_live:start().       # store + web page on http://localhost:18000;
                                   # then nodes(), rx(10), count(), stop()
```

Watch MQTT with `mosquitto_sub -h localhost -t 'wisun/#' -v`; send with
`mosquitto_pub -h localhost -t wisun/tx -m '{"to":"fd00::204:4:4:4","text":"hi"}'`.

## Next

1. Three small fixes found in the v0.2.3d live run (ROADMAP open items): `force_ping` for the MQTT keepalive, `?M` sent again until the MAC arrives, the real start time in `wisun/status`
2. v0.2.4: wisun_mesh and wisun_store (with Yaws) as daemons (OTP releases)
3. v0.2.5 to v0.2.8: CoAP between the Contiki-NG motes and the root, with MQTT unchanged outside (see the ROADMAP)
