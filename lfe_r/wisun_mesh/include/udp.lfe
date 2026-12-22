;;; File    : udp.lfe (include)
;;; Purpose : A UDP datagram as a record.
;;;
;;; Record version of the map in wisun_mesh/src/udp.erl (v0.2.3).

(defrecord datagram
  (src_port 0)          ; 16 bits
  (dst_port 0)          ; 16 bits
  (length 8)            ; header + data
  (checksum 0)          ; 16 bits
  (data #b()))
