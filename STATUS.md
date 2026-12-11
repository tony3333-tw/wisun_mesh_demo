# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.2.0 (in progress): node registry + MQTT**

| Part | State |
|---|---|
| v0.2.0a: route events (`rpl_root_server:subscribe/1`), `node_registry` (hops, first/last heard, reachable, JSON) | ✅ DAO → `{route, …}`, expiry or No-Path → `{gone, …}` (fake radio); registry and its JSON tested |
| v0.2.0b: `wisun_mqtt` (emqtt): `mesh/node`, `mesh/rx`, `mesh/tx`, `mesh/status` | ✅ `mesh/tx` parsing and `mesh/rx` JSON tested; with a fake radio and no broker, node 2 enters the registry and a `mesh/tx` reaches it as UDP |
| v0.2.0c: live with Cooja + Mosquitto (`mosquitto_sub -t 'mesh/#' -v`) | 🔄 next |

Done before: **v0.1.2 ✅** (tag `v0.1.2`): root hardening; live, nodes back 31 s after a root restart, and a node out of range left the table 3 minutes after its last DAO. **v0.1.1 ✅** (tag `v0.1.1`): UDP both ways. **v0.1.0 ✅** (tag `v0.1.0`): Erlang is the RPL root.

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)
- Erlang RPL root in Cooja, replacing `border-router.native`: DIOs on trickle, DAO → parent table, DAO-ACK and ping by source route
- UDP at the root: an Erlang process opens a port and gets the datagrams sent to it; `udp_send` replies down a source route; live echo to stock `rpl-udp` clients (`rpl_udp_live:run().`)
- Routes expire when a node stops refreshing its DAO; live, a node moved out of range left the table 3 minutes after its last DAO
- After a restart the root asks first (multicast DIS), listens 10 s, and moves to a new DODAG version if the nodes still hold the old one; live, all 3 nodes were back in 31 s
- Route events for subscribers, and a node registry with hops and JSON for `mesh/node/<addr>` (offline so far)
- MQTT connector `wisun_mqtt` (emqtt 1.16.1 from git, gun 2.1.0 and cowlib 2.13.0 pinned, as in `lora_mesh`); offline so far
- 99 offline tests, 0 failures

## How to check

```bash
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
1> rpl_udp_live:run().             # with sim/br_cooja_udp.csc: echo each "hello N"
1> rpl_root_live:watch().          # 3-minute routes; prints the table when it changes
```

## Next

1. v0.2.0c: live run with Cooja and Mosquitto, then tag v0.2.0
