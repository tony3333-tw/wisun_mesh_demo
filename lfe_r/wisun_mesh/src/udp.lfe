;;; File    : udp.lfe
;;; Purpose : UDP (RFC 768) decode, encode and checksum.
;;;
;;; Record version of wisun_mesh/src/udp.erl (v0.2.3): a datagram is the
;;; record `datagram` (include/udp.lfe), and checksum_ok/1 takes a
;;; lowpan `packet` record. The real code and lfe/ use maps.

(defmodule udp
  "UDP datagrams. Input is the payload of a lowpan packet whose
  next_header is 17 (lowpan rebuilds the compressed UDP header into a
  plain one). A datagram is a `datagram` record (include/udp.lfe)."
  (export (decode 1) (encode 5) (checksum 3) (checksum_ok 1)))

(include-file "../include/lowpan.lfe")
(include-file "../include/udp.lfe")

(defmacro NH_UDP () 17)

;;; Decoding and encoding

(defun decode
  "bin -> #(ok datagram) | #(error malformed)"
  ([(binary (src-port (size 16)) (dst-port (size 16)) (len (size 16))
            (csum (size 16)) (data binary))]
   (when (=:= len (+ 8 (byte_size data))))
   `#(ok ,(make-datagram src_port src-port
                         dst_port dst-port
                         length len
                         checksum csum
                         data data)))
  ([_bin] #(error malformed)))

(defun encode (src dst src-port dst-port data)
  "src dst src-port dst-port data -> bin
  A UDP datagram with its checksum, ready to be the payload of a lowpan
  packet with next_header 17. dst must be the final destination, as
  for checksum/3."
  (let* ((len (+ 8 (byte_size data)))
         (zero (binary (src-port (size 16)) (dst-port (size 16))
                       (len (size 16)) (0 (size 16)) (data binary)))
         (csum (checksum src dst zero)))
    (binary (src-port (size 16)) (dst-port (size 16))
            (len (size 16)) (csum (size 16)) (data binary))))

;;; Checksum

(defun checksum
  "src dst datagram -> 1..#xffff
  The checksum for a UDP datagram, as if its checksum field were zero.
  dst must be the final destination (icmpv6:final_dst/1). A result of 0
  is sent as #xffff (RFC 768)."
  ([src dst (binary (src-port (size 16)) (dst-port (size 16)) (len (size 16))
                    (_csum (size 16)) (data binary))]
   (let ((sum (ones_sum (binary (src binary)
                                (dst binary)
                                (len (size 32))
                                (0 (size 24))
                                ((NH_UDP))
                                (src-port (size 16))
                                (dst-port (size 16))
                                (len (size 16))
                                (0 (size 16))
                                (data binary)))))
     (case (band (bnot sum) #xffff)
       (0 #xffff)
       (csum csum)))))

(defun checksum_ok
  "packet -> boolean
  True when the UDP checksum in a decoded lowpan packet is right."
  ([(= (match-packet src src payload datagram) packet)]
   (let ((dst (icmpv6:final_dst packet))
         (len (byte_size datagram)))
     (=:= (ones_sum (binary (src binary)
                            (dst binary)
                            (len (size 32))
                            (0 (size 24))
                            ((NH_UDP))
                            (datagram binary)))
          #xffff))))

;;; Internal (the same as in icmpv6; to move into a shared module later)

;; The 16-bit ones' complement sum, padding an odd length with a zero.
(defun ones_sum
  ([bin] (when (=:= (rem (byte_size bin) 2) 1))
   (ones_sum (binary (bin binary) 0)))
  ([bin]
   (fold (lists:sum (lc ((<= (binary (w (size 16))) bin)) w)))))

(defun fold
  ([sum] (when (> sum #xffff))
   (fold (+ (band sum #xffff) (bsr sum 16))))
  ([sum] sum))
