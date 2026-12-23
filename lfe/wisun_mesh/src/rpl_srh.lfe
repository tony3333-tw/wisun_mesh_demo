;;; File    : rpl_srh.lfe
;;; Purpose : RPL source routing header (RFC 6554), in the raw form that
;;;           lowpan keeps for a routing extension header.
;;;
;;; LFE reading copy of wisun_mesh/src/rpl_srh.erl (v0.2.3).

(defmodule rpl_srh
  "RPL source routing header, raw: routing type, segments left,
  CmprI:4, CmprE:4, Pad:4, Reserved:20, addresses, padding.
  encode/1 makes the same choices as Contiki-NG's insert_srh_header()
  (os/net/routing/rpl-lite/rpl-ext-header.c)."
  (export (encode 1) (hops 2)))

(defmacro TYPE_SRH () 3)

(defun encode
  "path -> #(ipv6-dst raw-header)
  path = (first-hop ... destination): the nodes from the root's child
  down to the destination, root not included. The IPv6 destination is
  the first hop. A direct child still gets a header, with no
  addresses (RFC 6553)."
  ([(= (cons first-hop rest) path)]
   (let* ((final (lists:last path))
          ;; Bytes every hop before the destination shares with it.
          (cmpr (lists:min (cons 15 (lc ((<- h (lists:droplast path)))
                                      (common h final)))))
          (addrs (bc ((<- h rest))
                   (binary ((binary:part h cmpr (- 16 cmpr)) binary))))
          (len (+ 8 (byte_size addrs)))
          (pad (rem (- 8 (rem len 8)) 8)))
     `#(,first-hop
        ,(binary ((TYPE_SRH))
                 ((length rest))
                 (cmpr (size 4))
                 (cmpr (size 4))
                 (pad (size 4))
                 (0 (size 20))
                 (addrs binary)
                 (0 (size (* pad 8))))))))

(defun hops
  "dst raw-header -> (first-hop ... destination)
  The whole path, from the IPv6 destination and the raw header as it
  was before any segment was used."
  ([dst (binary ((TYPE_SRH)) seg-left (cmpr-i (size 4)) (cmpr-e (size 4))
                (pad (size 4)) (_ (size 20)) (rest binary))]
   (let ((addrs (binary:part rest 0 (- (byte_size rest) pad))))
     (cons dst (addrs seg-left cmpr-i cmpr-e dst addrs)))))

;; Each address keeps its last (16 - CmprI) bytes, the last one
;; (16 - CmprE); the elided first bytes come from the IPv6 destination.
(defun addrs
  ([0 _cmpr-i _cmpr-e _dst _bin] ())
  ([1 _cmpr-i cmpr-e dst bin]
   (list (binary ((binary:part dst 0 cmpr-e) binary) (bin binary))))
  ([n cmpr-i cmpr-e dst bin]
   (let* ((size (- 16 cmpr-i))
          ((binary (a binary (size size)) (rest binary)) bin))
     (cons (binary ((binary:part dst 0 cmpr-i) binary) (a binary))
           (addrs (- n 1) cmpr-i cmpr-e dst rest)))))

;; How many leading bytes two addresses share.
(defun common
  ([(binary b (r1 binary)) (binary b (r2 binary))]
   (+ 1 (common r1 r2)))
  ([_ _] 0))
