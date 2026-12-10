# Status

_Updated with every commit. Plan: [ROADMAP.md](ROADMAP.md) · Details: [wisun_mesh/CHANGELOG.md](wisun_mesh/CHANGELOG.md)_

## Now

**v0.1.0 (in progress): Erlang becomes the RPL root**

| Part | State |
|---|---|
| v0.1.0a: `icmpv6` encode, `rpl_srh` | ✅ root DIO and DAO-ACKs byte for byte |
| v0.1.0b: `rpl_root` (pure) | ✅ captured DAOs in, captured DAO-ACKs out |
| v0.1.0c: `trickle`, `rpl_root_server`, `rpl_root_live` | 🔄 offline tests written; live run in Cooja next |

## Works today

- Read every packet: SLIP, slip-radio commands, 802.15.4, 6LoWPAN (IPHC, NHC, UDP), ICMPv6, RPL, UDP
- Send packets byte-identical to Contiki-NG's native border router
- Live link-local ping to node 2 in Cooja (`br_radio_live:ping().`)

## How to check

```bash
cd wisun_mesh
rebar3 eunit                       # offline tests
rebar3 shell                       # live, with Cooja running sim/br_cooja.csc
1> rpl_root_live:run().            # Erlang as root: nodes join, ping node 4
```

## Next

1. Live run of `rpl_root_live:run().` in Cooja → tag **v0.1.0**
2. v0.1.1: UDP uplink from stock `rpl-udp` clients
