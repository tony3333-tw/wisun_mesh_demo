# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.1.1 (in progress): UDP from the nodes to Erlang, and replies back**

| Part | State |
|---|---|
| v0.1.1a: `udp:encode/5` | ✅ all 54 captured datagrams re-encode byte for byte |
| v0.1.1b: `br_udp` (port registry), UDP open/close/send in `rpl_root_server` | ✅ captured datagrams reach the port owner; reply to node 4 by source route (fake radio) |
| v0.1.1c: `rpl_udp_live` (echo on port 5678, like Contiki's `udp-server`) | 🔄 next: live run with `sim/br_cooja_udp.csc` |

Done: **v0.1.0 ✅** (tag `v0.1.0`): Erlang is the RPL root. Live in Cooja on 2026-12-10, nodes 2, 3, 4 joined as a chain 1 ← 2 ← 3 ← 4, and a ping to node 4 over a 2-hop source route came back with a correct checksum.

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)
- Erlang RPL root in Cooja, replacing `border-router.native`: DIOs on trickle, DAO → parent table, DAO-ACK and ping by source route
- UDP at the root: an Erlang process opens a port and gets the datagrams sent to it; `udp_send` replies down a source route (offline so far)
- 73 offline tests, 0 failures

## How to check

```bash
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
```

## Next

1. v0.1.1c: live echo in Cooja; nodes print `Received response 'hello N'`
