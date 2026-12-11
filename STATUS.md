# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.1.2 ✅: root hardening**

| Part | State |
|---|---|
| v0.1.2a: route lifetimes in `rpl_root` (`expire/2`, lifetime options) | ✅ routes expire after lifetime × unit (30 × 60 s by default), refresh, 0xFF never; DIO unchanged without options |
| v0.1.2b: restart recovery (multicast DIS, listen, version bump) | ✅ a node still on version 240 means the first root DIO is 241; silence keeps 240 (fake radio) |
| v0.1.2c: live checks (`rpl_root_live:run()` twice; `rpl_root_live:watch()`) | ✅ live run passed |
| Live run (2026-12-11, `sim/br_cooja.csc`) | ✅ restart: all 3 nodes back in 31 s (first start: 52 s); 3-minute lifetime: mote 4 moved out of range, its route was gone at 04:00 (last DAO at 00:53), nodes 2 and 3 stayed |

Done before: **v0.1.1 ✅** (tag `v0.1.1`): UDP both ways; live, 15 `hello N` from the stock `rpl-udp` clients were echoed back. **v0.1.0 ✅** (tag `v0.1.0`): Erlang is the RPL root.

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)
- Erlang RPL root in Cooja, replacing `border-router.native`: DIOs on trickle, DAO → parent table, DAO-ACK and ping by source route
- UDP at the root: an Erlang process opens a port and gets the datagrams sent to it; `udp_send` replies down a source route; live echo to stock `rpl-udp` clients (`rpl_udp_live:run().`)
- Routes expire when a node stops refreshing its DAO; live, a node moved out of range left the table 3 minutes after its last DAO
- After a restart the root asks first (multicast DIS), listens 10 s, and moves to a new DODAG version if the nodes still hold the old one; live, all 3 nodes were back in 31 s
- 85 offline tests, 0 failures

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

1. v0.2.0: node registry + MQTT (`mesh/rx`, `mesh/node`, `mesh/tx` as in `lora_mesh`)
