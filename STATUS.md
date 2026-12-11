# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.1.2 (in progress): root hardening**

| Part | State |
|---|---|
| v0.1.2a: route lifetimes in `rpl_root` (`expire/2`, lifetime options) | ✅ routes expire after lifetime × unit (30 × 60 s by default), refresh, 0xFF never; DIO unchanged without options |
| v0.1.2b: restart recovery (multicast DIS, listen, version bump) | 🔄 next |
| v0.1.2c: live checks (restart twice; 3-minute lifetime, remove mote 4) | to do |

Done before: **v0.1.1 ✅** (tag `v0.1.1`): UDP both ways; live, 15 `hello N` from the stock `rpl-udp` clients were echoed back. **v0.1.0 ✅** (tag `v0.1.0`): Erlang is the RPL root.

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)
- Erlang RPL root in Cooja, replacing `border-router.native`: DIOs on trickle, DAO → parent table, DAO-ACK and ping by source route
- UDP at the root: an Erlang process opens a port and gets the datagrams sent to it; `udp_send` replies down a source route; live echo to stock `rpl-udp` clients (`rpl_udp_live:run().`)
- Routes expire when a node stops refreshing its DAO (offline so far)
- 79 offline tests, 0 failures

## How to check

```bash
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
1> rpl_udp_live:run().             # with sim/br_cooja_udp.csc: echo each "hello N"
```

## Next

1. v0.1.2b: after an Erlang restart, nodes already in the DODAG send fresh DAOs within seconds
