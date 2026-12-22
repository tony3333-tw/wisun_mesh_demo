;;; File    : lowpan.lfe (include)
;;; Purpose : The decompressed IPv6 packet as a record, for lowpan and
;;;           the modules that read it (udp, icmpv6, the border router).
;;;
;;; Record version of the map in wisun_mesh/src/lowpan.erl (v0.2.3).

;; Addresses are 16-byte binaries. Extension headers are kept raw:
;; ext is a list of #(name raw-bytes), name one of hop_by_hop routing
;; fragment dest_opts mobility ipv6 #(ext n).
(defrecord packet
  (traffic_class 0)     ; byte
  (flow_label 0)        ; 20 bits
  (hop_limit 64)        ; byte
  (src #b())            ; 16 bytes
  (dst #b())            ; 16 bytes
  (ext ())              ; [#(name raw)]
  (next_header 0)       ; byte: 17 UDP, 58 ICMPv6
  (payload #b()))
