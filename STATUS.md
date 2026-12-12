# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.2.2 ✅: web page on port 18000 (Yaws inside wisun_store's node)**

| Part | State |
|---|---|
| v0.2.2a: `wisun_web_html` (the page's HTML, escaped), `wisun_store:send/2` (`wisun/tx`) | ✅ 6 tests: escaping, "… ago", status, node table, message table, the `wisun/tx` JSON |
| v0.2.2b: `wisun_web` (Yaws 2.2.0 embedded on :18000) and the `.yaws` pages with htmx | ✅ compiles clean; 11 tests unchanged |
| v0.2.2c: live: Cooja → wisun_mesh → Mosquitto → wisun_store → browser | ✅ live run passed |
| Live run (2026-12-12, `sim/br_cooja_udp.csc`) | ✅ Yaws listening on 0.0.0.0:18000 inside `wisun_store@ada`; the page showed status, nodes and messages, refreshing by itself; a message from the send form reached node 4 (`Received response 'hi from xxx444'`, node 4's Rx count 1) |

Yaws: your own build at `~/ddyw/yw27343` (tag `yaws-2.2.0`, built with `rebar3`; its `rebar.config` needs the `pc` plugin at v1.15.0 instead of v1.11.0 to build on OTP 27).

Done before: **v0.2.1 ✅** (tag `v0.2.1`): prefix `wisun/`; `wisun_store` keeps nodes and messages in Mnesia on disk, across a restart. **v0.2.0 ✅** (tag `v0.2.0`): node registry + MQTT; live with Cooja and Mosquitto, nodes with hops 1, 2, 3, `hello N` received, sends answered on the motes. **v0.1.2 ✅** (tag `v0.1.2`): root hardening; live, nodes back 31 s after a root restart, and a node out of range left the table 3 minutes after its last DAO. **v0.1.1 ✅** (tag `v0.1.1`): UDP both ways. **v0.1.0 ✅** (tag `v0.1.0`): Erlang is the RPL root.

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
- Web page on http://localhost:18000 (Yaws embedded in `wisun_store`'s node, htmx): status, nodes, latest messages every 5 s, and a send form that reaches the motes through `wisun/tx`
- 99 offline tests in `wisun_mesh` and 11 in `wisun_store`, 0 failures

## How to check

```bash
cd wisun_store && rebar3 eunit && cd ..   # wisun_store's offline tests
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
1> rpl_udp_live:run().             # with sim/br_cooja_udp.csc: echo each "hello N"
1> rpl_root_live:watch().          # 3-minute routes; prints the table when it changes
1> wisun_mqtt_live:start().        # with sim/br_cooja_udp.csc and Mosquitto: MQTT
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

1. v0.2.3: topology view in the page
2. v0.2.4: wisun_mesh and wisun_store (with Yaws) as daemons (OTP releases)
