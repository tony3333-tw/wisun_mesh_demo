# Diagrams

Charts for explaining the design to others. GitHub draws the charts
below; each also exists as a `.mmd` file in this folder, the source to
render large with mermaid-cli:

    mmdc -i stack_overview.mmd -o stack_overview.svg

The `.mmd` files start with a small style block (neutral theme, smooth
arrows, Noto fonts; Chinese needs `fonts-noto-cjk` where mmdc runs).
GitHub uses its own style, so the charts on this page look a little
different from a local render.

The plan lives in ROADMAP.md and the current state in STATUS.md; this
folder only explains how things work. Charts about the LFE reading copy
are in `lfe/README.md`.

## Overview

### The whole stack

How a frame from the slip-radio climbs up to MQTT and the web page, and how a source route goes back down. Start here. (`stack_overview.mmd`)

```mermaid
flowchart TB
    COOJA["Cooja: mote 1 (slip-radio)<br/>Serial Socket, TCP 60001"] --> SL["slip_link / br_radio<br/>slip_codec: frames · slip_cmd: ?M !S !R"]
    SL --> MAC["mac154<br/>802.15.4 frame"]
    MAC --> LP["lowpan<br/>6LoWPAN → IPv6 packet"]
    LP --> NH{"next header?"}
    NH -- "58" --> IC["icmpv6<br/>DIS · DIO · DAO · DAO-ACK"]
    NH -- "17" --> UDP["udp<br/>the motes' hello N"]
    IC --> ROOT["rpl_root (+ rpl_root_server)<br/>routes, version, trickle"]
    UDP --> BRU["br_udp"]
    ROOT -- "source route down<br/>(rpl_srh)" --> LP
    BRU --> MQ["wisun_mqtt<br/>wisun/rx · wisun/node · wisun/status"]
    MQ --> MOS["Mosquitto :1883"]
    MOS --> ST["wisun_store<br/>Mnesia + Yaws page :18000"]
    ST -- "wisun/tx" --> MOS
    MOS -- "wisun/tx" --> MQ
```

### 節點加入網路（中文）

Node 4 joining the mesh, step by step: DIS, DIO, choosing a parent, DAO, DAO-ACK. (`node_join_zh.mmd`)

```mermaid
flowchart TB
    A["節點 4 開機"] --> B{"收到 DIO 了嗎？"}
    B -- "還沒" --> C["送出 DIS<br/>請 root 回 DIO"]
    C --> B
    B -- "收到了" --> D["選 node 3 當 parent"]
    D --> E["送出 DAO 給 root<br/>target fd00::204:4:4:4<br/>parent fd00::203:3:3:3"]
    E --> F["root 記下路由<br/>204 → 203，保留 3 × 60 秒"]
    F --> G["root 回 DAO-ACK"]
    G --> H(["節點 4 加入網路 ✅"])
```

## RPL root

### When the root sends a DIO (trickle)

The root starts with `trickle:new(4096, 8)`: the first DIOs come every few seconds, then less and less often, up to about 17.5 minutes; a multicast DIS starts it over. (`trickle.mmd`)

```mermaid
flowchart TB
    N["new(4096, 8)<br/>imin = 4096 ms<br/>imax = 4096 × 2^8 ms ≈ 17.5 min"] --> I["interval: i ms"]
    I --> F["fire_at(t, u)<br/>send the DIO at a random moment<br/>in [i/2, i)"]
    F --> W["wait until the end of the interval"]
    W --> X["next(t)<br/>i = min(2 × i, imax)"]
    X --> I
    R["reset(t)<br/>a multicast DIS arrived"] --> B["i = imin (4.1 s again)"]
    B --> I
```

### Root restart

After a restart the root listens and asks first, so that nodes still holding the old DODAG come back under a new version. (`root_restart.mmd`)

```mermaid
sequenceDiagram
    participant R as rpl_root (via its server)
    participant N as nodes still in the old DODAG

    Note over R: new/2: version 240, rank 128,<br/>dodag_id fd00:: + IID from the radio's MAC
    R->>R: listen/1 (listening = true)
    R->>N: dis_packet/1: multicast DIS to ff02::1a
    N-->>R: DIOs with the version they still hold
    Note over R: (step 5c) handle_dio notes<br/>the highest version in heard
    R->>R: start/1
    alt nothing heard (a new network)
        Note over R: keep version 240
    else nodes on our version or newer
        Note over R: version = lollipop_inc(the newer one)<br/>dtsn = 240: a global repair
    end
    R->>N: DIOs (trickle) with the new version
    N-->>R: every node rejoins and sends a fresh DAO
```

### `rpl_root:start/1`: which version

The decision at the end of listening, with two worked examples. (`root_start_decision.mmd`)

```mermaid
flowchart TB
    S["start(state)"] --> H{"heard?"}
    H -- "undefined<br/>(nothing heard)" --> K1["listening = false<br/>version stays"]
    H -- "a version" --> G{"ours newer<br/>than heard?"}
    G -- "yes" --> K2["listening = false<br/>version stays"]
    G -- "no" --> BASE{"heard newer<br/>than ours?"}
    BASE -- "yes" --> B1["base = heard"]
    BASE -- "no (equal)" --> B2["base = ours"]
    B1 --> INC["version = lollipop_inc(base)<br/>dtsn = 240"]
    B2 --> INC
    INC --> EX["examples:<br/>240 / 240 → 241<br/>240 / 241 → 242"]
```

### Source route (RFC 6554)

How the root reaches node 4 through nodes 2 and 3 in non-storing mode, and how the addresses are compressed. (`source_route.mmd`)

```mermaid
flowchart TB
    P["path below the root<br/>(node 2, node 3, node 4)"] --> E["rpl_srh:encode/1"]
    E --> C["cmpr = bytes all hops share<br/>with node 4: 9 (at most 15)"]
    C --> D["IPv6 destination<br/>= the first hop, node 2"]
    C --> H["routing header:<br/>node 3, node 4,<br/>each cut to its last 16 − 9 = 7 bytes"]
    H --> PAD["pad to a multiple of 8 bytes"]
    D --> HO["rpl_srh:hops/2<br/>(the reverse)"]
    PAD --> HO
    HO --> BACK["(node 2, node 3, node 4) again:<br/>the first 9 bytes come from node 2's address"]
```

## ICMPv6

### Decoding an ICMPv6 / RPL message

From bytes to a message: `body/3` picks the message, `option/2` the RPL option. (`icmpv6_decode.mmd`)

```mermaid
flowchart TB
    D["decode/1<br/>try … catch → #(error malformed)"] --> DD["do_decode/1<br/>type · code · checksum · rest"]
    DD --> B{"body/3<br/>type + code?"}
    B -- "128 / 129" --> BE["echo<br/>id seq data"]
    B -- "155, 0" --> BDIS["DIS<br/>flags"]
    B -- "155, 1" --> BDIO["DIO<br/>instance version rank<br/>G MOP Prf dtsn dodag_id"]
    B -- "155, 2" --> BDAO["DAO<br/>instance K D flags seq"]
    B -- "155, 3" --> BACK["DAO-ACK<br/>instance D seq status"]
    B -- "other" --> BO["other<br/>raw bytes"]
    BDAO --> DID["dodag_id/2<br/>D = 1: 16 bytes<br/>D = 0: undefined"]
    BACK --> DID
    BDIS --> OPTS["options/1<br/>walk type · length · value"]
    BDIO --> OPTS
    DID --> OPTS
    OPTS --> OPT{"option/2<br/>option type?"}
    OPT -- "4" --> O4["dodag_config"]
    OPT -- "5" --> O5["target"]
    OPT -- "6" --> O6["transit<br/>parent/1"]
    OPT -- "8" --> O8["prefix_info"]
```

### One DAO from node 4

The same path, following one real message: node 4 telling the root that its parent is node 3. (`icmpv6_dao_from_node4.mmd`)

```mermaid
flowchart TB
    A["payload from lowpan<br/>(next_header 58)"] --> S1["do_decode:<br/>type 155 · code 2 · checksum · rest"]
    S1 --> S2["body(155, 2, rest)<br/>instance 0 · K 1 · D 0 · flags 0 · seq N"]
    S2 --> S3["dodag_id(0, rest)<br/>D = 0 → undefined, nothing taken"]
    S3 --> S4["options(rest): first option<br/>type 5, length 18"]
    S4 --> S5["option(5, …) → target<br/>prefix_len 128<br/>prefix fd00::204:4:4:4  (who I am)"]
    S5 --> S6["options: next option<br/>type 6, length 20"]
    S6 --> S7["option(6, …) → transit<br/>path_lifetime 3<br/>parent fd00::203:3:3:3  (my parent)"]
    S7 --> S8["options(#b()) → () : done"]
    S8 --> R["msg: kind dao,<br/>body = dao with options (target, transit)"]
    R --> N["→ rpl_root (step 5c) learns:<br/>204's parent is 203, for 3 × 60 s"]
```

### Encoding

The mirror of decoding, plus where the checksum goes in. (`icmpv6_encode.mmd`)

```mermaid
flowchart TB
    E3["encode/3 src dst msg"] --> E1["encode/1<br/>checksum field = 0"]
    E1 --> EB["enc_body/2<br/>mirror of body/3"]
    EB --> EDID["enc_dodag_id/1"]
    EB --> EOS["enc_options/1"]
    EOS --> EO["enc_option/1<br/>mirror of option/2"]
    EO --> TLV["tlv/2<br/>type · length · value"]
    E1 --> CS["checksum/3<br/>over the zero-checksum bytes"]
    CS --> PUT["encode/3 puts the value<br/>into bytes 3-4"]
```

### Checksum and the final destination

Why the checksum uses the last address of a source route, not the first hop. (`icmpv6_checksum.mmd`)

```mermaid
flowchart TB
    OK["checksum_ok/1<br/>a received packet"] --> FD["final_dst/1"]
    FD --> Q{"routing header with<br/>segments left?"}
    Q -- "yes" --> SL["srh_last/2<br/>last address of the source route"]
    Q -- "no" --> DST["the IPv6 dst"]
    SL --> PH["pseudo header:<br/>src · final dst · length · 58"]
    DST --> PH
    PH --> SUM["ones_sum/1 → fold/1"]
    SUM --> R{"= #xffff ?"}
    R -- "yes" --> T["true"]
    R -- "no" --> F["false"]
```
