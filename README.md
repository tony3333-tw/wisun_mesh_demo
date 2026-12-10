# wisun_mesh_demo

Erlang border router for a 6LoWPAN/RPL mesh (Contiki-NG nodes in Cooja first,
real boards later), in the style of lora_mesh_demo. Planned path to Wi-SUN.

- `wisun_mesh/` – Erlang app (Apache-2.0)
- `sim/br_cooja.csc` – Cooja sim: slip-radio + 3 hello-world motes (RPL only)
- `sim/br_cooja_udp.csc` – the same sim with stock `rpl-udp` clients
- `wisun_mesh/test/captures/br_cooja_ref.pcap` – reference SLIP traffic from Contiki-NG's native border router (27 frames: RPL + ping)
- `wisun_mesh/test/captures/br_cooja_udp.pcap` – the same with `rpl-udp` clients (128 frames, 54 UDP datagrams)
- `ROADMAP.md` – plan and progress
