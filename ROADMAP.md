# wisun_mesh_demo — Roadmap

Erlang border router (BR) for a 6LoWPAN/RPL mesh.
Erlang takes over the role of Contiki-NG's `border-router.native`
and talks directly to a **slip-radio** node.

> Draft plan. Versions up to v0.2.3 are done (see
> `wisun_mesh/CHANGELOG.md`); later numbers are proposals.

---

## 1. Architecture

```mermaid
flowchart LR
    subgraph Mesh["Mesh (Cooja now, real boards later)"]
        N1["udp-client mote"]
        N2["udp-client mote"]
        SR["slip-radio mote<br/>(radio + CSMA only)"]
        N1 -.-|"802.15.4"| SR
        N2 -.-|"802.15.4"| SR
        N1 -.-|"802.15.4"| N2
    end

    subgraph Link["Serial link"]
        T1["Cooja Serial Socket<br/>TCP :60001"]
        T2["socat TCP ⇄ /dev/ttyACM0<br/>(nRF52840 / CC1352R1)"]
    end

    SR --> T1
    SR -.-> T2

    subgraph BR["wisun_mesh (Erlang BR)"]
        direction TB
        LK["slip_link ✅<br/>TCP link, ?M on connect"]
        SC["slip_codec ✅<br/>SLIP framing"]
        CMD["slip_cmd ✅<br/>!S !R ?M !M ?V !V"]
        MAC["mac154 ✅<br/>802.15.4 frames"]
        PA["br_tx ✅ · br_radio ✅<br/>!S attributes, session id,<br/>!R matching"]
        LP["lowpan ✅ decode + encode<br/>IPHC + UDP NHC"]
        IP["icmpv6 ✅ · udp ✅<br/>decode + checksum"]
        RPL["rpl_root<br/>DIO / DIS / DAO / DAO-ACK<br/>non-storing + SRH"]
        APP["node registry<br/>UDP endpoints"]
        LK --> SC --> CMD --> MAC --> LP --> IP
        CMD --- PA
        IP <--> RPL
        IP <--> APP
    end

    T1 --> LK
    T2 -.-> LK

    APP --> MQ["MQTT<br/>wisun/rx · wisun/node · wisun/tx"]
    MQ --> ST["wisun_store<br/>(second Erlang node, Mnesia)"]
    ST --> WEB["Yaws :18000 + htmx<br/>(nodes, messages, topology)"]
```

**Design choices**

- **One transport for every setup.** Erlang only speaks TCP.
  Cooja's Serial Socket is TCP already; for a real dongle,
  `socat` turns `/dev/ttyACM0` into a TCP port.
  No serial-port library is needed, and Cooja and real boards share
  the same code path.
- **No tun at first.** Erlang ends the UDP traffic itself
  (like `lora_mesh`), so it needs no root rights and no Linux routing.
  A tun interface is an optional later step.
- **Erlang is the RPL root.** The stock `rpl-udp` client sends to the
  root, so once Erlang is the root it can receive client data
  with no changes to the mote firmware.
- **`border-router.native` is the reference.** Each layer is tested
  against captures of the native BR in the same Cooja simulations:
  `br_cooja_ref.pcap` (27 frames: RPL + ping) and
  `br_cooja_udp.pcap` (128 frames: RPL + stock `rpl-udp` traffic).

---

## 2. Roadmap

```mermaid
flowchart TB
    subgraph S0["Stage 0 · Wire and decode ✅"]
        V001["v0.0.1 ✅<br/>rebar3 skeleton<br/>reference capture"]
        V002["v0.0.2 ✅<br/>slip_codec + slip_cmd"]
        V003["v0.0.3 ✅<br/>slip_link (TCP, ?M)<br/>Cooja sim without C BR"]
        V004["v0.0.4 ✅<br/>mac154 frames"]
        V005["v0.0.5 ✅<br/>lowpan IPHC decode"]
        V001 --> V002 --> V003 --> V004 --> V005
    end

    subgraph S1["Stage 1 · Read and send packets"]
        V006["v0.0.6 ✅<br/>icmpv6 + udp decode<br/>UDP NHC, UDP capture"]
        V007["v0.0.7 ✅<br/>send path: IPHC encode,<br/>br_tx, br_radio, live ping"]
        V006 --> V007
    end

    subgraph S2["Stage 2 · Erlang becomes the root"]
        V010["v0.1.0 ✅<br/>rpl_root: DIO out,<br/>DIS / DAO in, DAO-ACK"]
        V011["v0.1.1 ✅<br/>UDP uplink<br/>from stock rpl-udp"]
        V012["v0.1.2 ✅<br/>root hardening:<br/>route expiry, restart"]
        V010 --> V011 --> V012
    end

    subgraph S3["Stage 3 · Application"]
        V020["v0.2.0 ✅<br/>node registry + MQTT"]
        V021["v0.2.1 ✅<br/>prefix wisun/<br/>wisun_store: MQTT → Mnesia"]
        V022["v0.2.2 ✅<br/>Yaws :18000 + htmx<br/>nodes, messages, send"]
        V023["v0.2.3<br/>topology view<br/>ehtml + records"]
        V024["v0.2.4<br/>daemons: OTP releases<br/>wisun_mesh, wisun_store"]
        V020 --> V021 --> V022 --> V023 --> V024
    end

    subgraph S3b["Stage 3b · CoAP (Contiki-NG motes)"]
        V025["v0.2.5<br/>see the traffic:<br/>wisun_pcap + trace"]
        V026["v0.2.6<br/>CoAP reference:<br/>coap motes + native BR<br/>+ coap-client"]
        V027["v0.2.7<br/>wisun_coap codec<br/>(records)"]
        V028["v0.2.8<br/>CoAP ⇄ MQTT:<br/>Observe up, CON POST down,<br/>delivered / timeout"]
        V025 --> V026 --> V027 --> V028
    end

    subgraph S4["Stage 4 · Real radios"]
        V030["v0.3.0<br/>nRF52840 Dongles<br/>socat + sniffer check"]
        V040["v0.4.0<br/>CC1352R1<br/>sub-GHz"]
        V030 --> V040
    end

    subgraph S5["Stage 5 · Later"]
        V05x["v0.5.x<br/>optional tun · LFE twin<br/>Wi-SUN study"]
    end

    V005 --> V006
    V007 --> V010
    V012 --> V020
    V024 --> V025
    V028 --> V030
    V040 --> V05x
```

### Stage details

| Version | Goal | Modules | Done when |
|---|---|---|---|
| v0.0.1 ✅ | Skeleton | rebar3 app, `br_cooja_ref.pcap` | — |
| v0.0.2 ✅ | Wire protocol | `slip_codec`, `slip_cmd` | 10 tests on the capture |
| v0.0.3 ✅ | Live link | `slip_link` (gen_server, `?M` on connect, reconnect), `sim/br_cooja.csc` | MAC `00:01:00:01:00:01:00:01` and RPL DIS from node 2 seen live |
| v0.0.4 ✅ | Frames | `mac154` (802.15.4-2006, no security) | All 27 reference frames decode |
| v0.0.5 ✅ | 6LoWPAN decode | `lowpan` (IPHC, contexts, multicast; NHC ext. headers kept raw) | DIO / DAO / DAO-ACK and ping request / reply decode |
| v0.0.6 ✅ | Read every packet | `icmpv6` (echo, RPL DIS / DIO / DAO / DAO-ACK and options, checksum via SRH final destination), `udp`, UDP NHC in `lowpan`, `sim/br_cooja_udp.csc` + `br_cooja_udp.pcap` | All 27 + 128 reference frames decode, every checksum right; 36 tests |
| v0.0.7 ✅ | Send path | `lowpan` encode (same choices as Contiki-NG), `br_tx` (802.15.4 frame + `!S` with attributes), `br_radio` (gen_server: session ids, `!R` matching, rx decode), `br_radio_live` | All 155 captured frames and all 74 `!S` commands rebuilt byte for byte; live link-local ping to node 2 in Cooja answered; 48 tests |
| v0.1.0 ✅ | Erlang is the RPL root | `rpl_root` (DIO with trickle timer, DIS reply, DAO → parent table, DAO-ACK) | Motes join and get a rank with Erlang instead of `border-router.native` |
| v0.1.1 ✅ | Uplink | `br_udp` (port registry) | Stock `rpl-udp` client data reaches an Erlang process: live, 15 "hello N" from nodes 2, 3, 4 reached `rpl_udp_live` and were echoed back; 73 tests |
| v0.1.2 ✅ | Root hardening | route lifetimes (`rpl_root:expire/2`), restart recovery (multicast DIS, DODAG version bump) | Routes of silent nodes expire; after an Erlang restart the nodes are back within about 30 s. (The old v0.1.2 goal, downlink by SRH to a multi-hop node, was met live in v0.1.0 and v0.1.1.) Live: restart, all 3 nodes back in 31 s; mote 4 out of range, route gone 3 minutes after its last DAO; 85 tests |
| v0.2.0 ✅ | Application | `node_registry`, MQTT client (`wisun_mqtt`, emqtt) | `mesh/rx`, `mesh/node`, `mesh/tx` work as in `lora_mesh`: live with Cooja and Mosquitto, 3 nodes with hops 1, 2, 3, `hello N` on `mesh/rx`, `mesh/tx` answered on the motes; 99 tests |
| v0.2.1 ✅ | Store | MQTT prefix `wisun/`; `wisun_store` on a second Erlang node: subscribes `wisun/#`, writes Mnesia (`wisun_node`, `wisun_rx` one row per message, last 15 000 in total, `wisun_status`) | Live data from Cooja ends up in Mnesia; wisun_mesh itself is unchanged apart from the prefix. Live: all 3 nodes from the retained `wisun/node`, messages newest first, 178 messages back from disk after a restart; 99 + 5 tests |
| v0.2.2 ✅ | Web | Yaws 2.2.0 embedded in `wisun_store`'s node on port 18000 (`wisun_web`), `.yaws` pages + htmx, reading Mnesia locally; sending through `wisun/tx` | Node table, latest messages, a send form: live, the page refreshed by itself and a sent message reached node 4; 11 tests in `wisun_store` |
| v0.2.3 | Topology | tree view in the browser (a, b); `wisun_store` rewritten with records and Yaws `{ehtml, …}` terms (c); page update check and a drop-down that refreshes (d) | Like Cooja's network view; an open tab picks up a new page without Ctrl+F5 |
| v0.2.4 | Daemons | supervisors, `sys.config`, `rebar3 release` for wisun_mesh and wisun_store (wisun_store's release includes Yaws, since v0.2.2 runs Yaws inside its node) | `bin/wisun_mesh daemon` and `bin/wisun_store daemon` start by themselves, restart on a crash, and keep running without a terminal |
| v0.2.5 | See the traffic | `wisun_pcap` (pcap file, LINKTYPE_IPV6 = 229, every packet in and out of the root), a trace line per packet in the shell | Wireshark opens the file and decodes today's RPL and UDP traffic with no "malformed" packets |
| v0.2.6 | CoAP reference | a Cooja sim with Contiki-NG CoAP motes (`os/net/app-layer/coap`; resources like `/sensors/hello` with Observe and `/actuators/text`), run with `border-router.native` and libcoap's `coap-client-notls` over `tun0`; reference capture | GET, Observe and POST answered by the motes; the capture is kept as test data, as `br_cooja_udp.pcap` was |
| v0.2.7 | CoAP codec | `wisun_coap` (RFC 7252 header, token, options, payload as records; message ids and tokens; CON retries) | Every CoAP message in the v0.2.6 capture decodes and encodes back byte for byte |
| v0.2.8 | CoAP and MQTT | `wisun_coap` on port 5683 through `br_udp`: Observe notifications → `wisun/rx/<addr>`; `wisun/tx` → CON POST, the ACK or a timeout → a result topic; the page shows "Delivered" or "Not delivered" | Same live checks as v0.2.0–v0.2.3 with CoAP motes; the page's send result comes from the node itself |
| v0.3.0 | First real radios | `socat` setup script, docs | 3 dongles + 1 sniffer dongle; same tests as Cooja |
| v0.4.0 | Sub-GHz | config only | Same as v0.3.0 on CC1352R1 |
| v0.5.x | Later | tun (optional), LFE twin, Wi-SUN study | — |

**Open items carried forward**

- Stale retained nodes (seen in v0.2.3): `wisun/node/<addr>` is retained,
  so if wisun_mesh restarts while a node is out of range, the new root
  never hears from it and the broker keeps its old `"reachable": true`
  for good. Fix: on start, `wisun_mqtt` marks every retained node it does
  not know as unreachable.
- The web page's send result means "published on `wisun/tx`", not
  "delivered": UDP has no receipt. Planned fix: CoAP confirmable
  messages, where the node itself answers with an ACK (v0.2.8).
- The root asks the slip-radio for its MAC (`?M`) only once, when
  `slip_link` connects (seen in v0.2.3c): if the simulation is not
  running yet, the answer never comes, `dodag_id/1` stays
  `{error, no_root}` and the motes print "Not reachable yet" for good.
  Workaround: start the simulation first, or restart the root.
  Fix: `slip_link` sends `?M` again every few seconds until the MAC
  arrives.
- The send form's drop-down is built once, when `index.yaws` runs
  (seen in v0.2.3c): a node that joins later is missing until a full
  reload. Fixed in v0.2.3d: the drop-down fills itself from
  `targets.yaws`.
- MQTT keepalive gap (seen in v0.2.3d): Mosquitto closed `wisun_store`'s
  connection twice ("exceeded timeout", 01:53 and 02:18), and it
  reconnected 5 s later. emqtt by default pings only when it sent no
  bytes since its last 60 s tick; `wisun_store` sends little (PUBACKs
  for `wisun/node`), so a PUBACK just after one tick can leave up to
  about 119 s of silence, more than the broker's 1.5 × 60 = 90 s.
  `wisun_mesh` publishes every few seconds and is not hit. Fix:
  `{force_ping, true}` in both MQTT clients.
- "online (since …)" on the page is when `wisun_store` last received
  the retained `wisun/status`, not when wisun_mesh came online (seen in
  v0.2.3d: it reset after a `wisun_store` reconnect). Fix: `wisun_mqtt`
  puts the time in the message, `{"online": true, "since": …}`, and
  the page shows that.
- The message box keeps its text after a send, so the update check
  shows the reload bar instead of reloading until the box is cleared
  by hand (seen in v0.2.3d). Possible fix: clear the box after a
  successful send.
- `!V` (set channel / PAN ID) is decoded since v0.0.2 but not yet sent
  by `slip_link`; needed for real radios (v0.3.0).
- NHC extension headers are still kept raw; the RPL hop-by-hop
  option (RPI) gets parsed when `rpl_root` needs it (v0.1.0).
- The one's-complement checksum helper is in both `icmpv6` and `udp`;
  move it to a shared module when a third user (e.g. `rpl_root`) needs it.

---

## 3. Test method

```mermaid
flowchart LR
    SIM["Same Cooja .csc<br/>slip-radio + clients"]
    SIM --> A["Run A:<br/>border-router.native<br/>-a 127.0.0.1 -p 60001"]
    SIM --> B["Run B:<br/>wisun_mesh (Erlang)"]
    A --> PA["capture A (.pcap)"]
    B --> PB["capture B (.pcap)"]
    PA --> CMP{"compare:<br/>handshake · DIO · DAO<br/>UDP payloads"}
    PB --> CMP
```

- Each version adds tests that decode reference captures.
- From v0.1.0 on, run A and run B use the same simulation, and the
  motes must behave the same (join, rank, UDP data).

---

## 4. Out of scope for now

- Link-layer security, EAPOL / RADIUS (Wi-SUN join)
- 6LoWPAN fragmentation (keep payloads small)
- TSCH (CSMA only, done inside slip-radio)
- AMICCOM / partner hardware (its stack is closed; see the
  `tunslip6` notes). That work is in the separate `wisun_ami_demo`
  repo. Amiccom's SDK has CoAP sample code; it gets looked at there
  once the real nodes arrive, not before.

---

## 5. Hardware list (stage 4)

| Item | Qty | Use |
|---|---|---|
| nRF52840 Dongle (PCA10059) | 4 | 1 slip-radio, 2 nodes, 1 sniffer |
| CC1352R1 LaunchPad | 3 | Sub-GHz stage |
| Raspberry Pi 4 | 1 | Runs the Erlang BR |
