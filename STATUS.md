# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.1.0 ✅: Erlang becomes the RPL root**

| Part | State |
|---|---|
| v0.1.0a: `icmpv6` encode, `rpl_srh` | ✅ root DIO and DAO-ACKs byte for byte |
| v0.1.0b: `rpl_root` (pure) | ✅ captured DAOs in, captured DAO-ACKs out |
| v0.1.0c: `trickle`, `rpl_root_server`, `rpl_root_live` | ✅ 66 offline tests; live run in Cooja passed |
| Live run (2026-12-10) | ✅ nodes 2, 3, 4 joined in ~50 s as a chain 1 ← 2 ← 3 ← 4; ping to node 4 over a 2-hop source route, checksum OK |

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)
- Erlang RPL root in Cooja, replacing `border-router.native`: DIOs on trickle, DAO → parent table, DAO-ACK and ping by source route
- 66 offline tests, 0 failures

## How to check

```bash
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
```

## Next

1. v0.1.1: UDP uplink from stock `rpl-udp` clients (`sim/br_cooja_udp.csc`)
2. Housekeeping: fold the root `CHANGELOG.md` (stops at v0.0.2) into `wisun_mesh/CHANGELOG.md`
