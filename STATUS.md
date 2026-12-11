# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.2.0 ✅: node registry + MQTT**

| Part | State |
|---|---|
| v0.2.0a: route events (`rpl_root_server:subscribe/1`), `node_registry` (hops, first/last heard, reachable, JSON) | ✅ DAO → `{route, …}`, expiry or No-Path → `{gone, …}` (fake radio); registry and its JSON tested |
| v0.2.0b: `wisun_mqtt` (emqtt): `mesh/node`, `mesh/rx`, `mesh/tx`, `mesh/status` | ✅ `mesh/tx` parsing and `mesh/rx` JSON tested; with a fake radio and no broker, node 2 enters the registry and a `mesh/tx` reaches it as UDP |
| v0.2.0c: `wisun_mqtt_live` (start/0, nodes/0, stop/0), live with Cooja + Mosquitto | ✅ live run passed |
| Live run (2026-12-11, `sim/br_cooja_udp.csc`, Mosquitto 2.0.11) | ✅ `mesh/status` online; `mesh/node` for nodes 2, 3, 4 with hops 1, 2, 3; `mesh/rx` from all three (`hello N`, over 100 each); `mesh/tx` to nodes 3 and 4 printed `Received response 'hi from MQTT'` on the motes; `stop()` gave `mesh/status` offline |

Done before: **v0.1.2 ✅** (tag `v0.1.2`): root hardening; live, nodes back 31 s after a root restart, and a node out of range left the table 3 minutes after its last DAO. **v0.1.1 ✅** (tag `v0.1.1`): UDP both ways. **v0.1.0 ✅** (tag `v0.1.0`): Erlang is the RPL root.

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)
- Erlang RPL root in Cooja, replacing `border-router.native`: DIOs on trickle, DAO → parent table, DAO-ACK and ping by source route
- UDP at the root: an Erlang process opens a port and gets the datagrams sent to it; `udp_send` replies down a source route; live echo to stock `rpl-udp` clients (`rpl_udp_live:run().`)
- Routes expire when a node stops refreshing its DAO; live, a node moved out of range left the table 3 minutes after its last DAO
- After a restart the root asks first (multicast DIS), listens 10 s, and moves to a new DODAG version if the nodes still hold the old one; live, all 3 nodes were back in 31 s
- MQTT, as in `lora_mesh`: `mesh/node/<addr>` (retained, with hops), `mesh/rx/<addr>`, `mesh/tx` and `mesh/status`; live with Cooja and Mosquitto (`wisun_mqtt_live:start().`)
- 99 offline tests, 0 failures

## How to check

```bash
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
1> rpl_udp_live:run().             # with sim/br_cooja_udp.csc: echo each "hello N"
1> rpl_root_live:watch().          # 3-minute routes; prints the table when it changes
1> wisun_mqtt_live:start().        # with sim/br_cooja_udp.csc and Mosquitto: MQTT
```

Watch MQTT with `mosquitto_sub -h localhost -t 'mesh/#' -v`; send with
`mosquitto_pub -h localhost -t mesh/tx -m '{"to":"fd00::204:4:4:4","text":"hi"}'`.

## Next

1. Decide the MQTT prefix: wisun_mesh and `lora_mesh` both use `mesh/` on the same broker
2. v0.2.1: Yaws + htmx dashboard (topology view), talking to MQTT only
