;;; File    : mac154.lfe
;;; Purpose : IEEE 802.15.4 MAC frames (2003/2006 format, no security
;;;           decoding). Frames from slip-radio carry no FCS.
;;;
;;; Record version of wisun_mesh/src/mac154.erl (v0.2.3): the frame is
;;; the record `frame` (include/mac154.lfe) instead of a map. The real
;;; code and lfe/ use the map.

(defmodule mac154
  "IEEE 802.15.4 MAC frames, as `frame` records."
  (export (decode 1) (encode 1)))

(include-file "../include/mac154.lfe")

;;; The two directions

(defun decode (bin)
  "bin -> #(ok frame) | #(error malformed)"
  (try
    `#(ok ,(do_decode bin))
    (catch
      (`#(error ,_ ,_) #(error malformed)))))

(defun encode
  "frame -> bin"
  ([(match-frame type type security sec pending pend ack_req ack-req
                 pan_comp pan-comp version version seq seq
                 dst_pan dst-pan dst dst src_pan src-pan src src
                 payload payload)]
   (let ((fcf (bor (type_num type)
                   (bsl (bit sec) 3)
                   (bsl (bit pend) 4)
                   (bsl (bit ack-req) 5)
                   (bsl (bit pan-comp) 6)
                   (bsl (mode dst) 10)
                   (bsl version 12)
                   (bsl (mode src) 14))))
     (binary (fcf (size 16) little)
             seq
             ((pan_bin dst-pan) binary)
             ((addr_bin dst) binary)
             ((pan_bin src-pan) binary)
             ((addr_bin src) binary)
             (payload binary)))))

;;; Internal: decoding

;; Frame control field (16 bits, little-endian):
;;   bits 0-2 type, 3 security, 4 pending, 5 ack_req, 6 pan_comp,
;;   10-11 dst mode, 12-13 version, 14-15 src mode.
(defun do_decode
  ([(binary (fcf (size 16) little) seq (rest0 binary))]
   (let* ((dst-mode (band (bsr fcf 10) 3))
          (src-mode (band (bsr fcf 14) 3))
          (pan-comp (=:= (band (bsr fcf 6) 1) 1))
          (`#(,dst-pan ,rest1) (pan (=/= dst-mode 0) rest0))
          (`#(,dst ,rest2) (addr dst-mode rest1))
          (src-pan-here (andalso (=/= src-mode 0)
                                 (not (andalso pan-comp (=/= dst-mode 0)))))
          (`#(,src-pan ,rest3) (pan src-pan-here rest2))
          (`#(,src ,payload) (addr src-mode rest3)))
     (make-frame type (type_atom (band fcf 7))
                 security (=:= (band (bsr fcf 3) 1) 1)
                 pending (=:= (band (bsr fcf 4) 1) 1)
                 ack_req (=:= (band (bsr fcf 5) 1) 1)
                 pan_comp pan-comp
                 version (band (bsr fcf 12) 3)
                 seq seq
                 dst_pan dst-pan
                 dst dst
                 src_pan src-pan
                 src src
                 payload payload))))

(defun pan
  (['false bin] `#(undefined ,bin))
  (['true (binary (pan (size 16) little) (rest binary))] `#(,pan ,rest)))

;; Mode 1 is reserved: no clause, so decode/1 returns #(error malformed).
(defun addr
  ([0 bin] `#(none ,bin))
  ([2 (binary (a (size 16) little) (rest binary))] `#(#(short ,a) ,rest))
  ([3 (binary (a binary (size 8)) (rest binary))] `#(#(long ,(reverse a)) ,rest)))

;;; Internal: encoding

(defun pan_bin
  (['undefined] #b())
  ([pan] (binary (pan (size 16) little))))

(defun addr_bin
  (['none] #b())
  ([`#(short ,a)] (binary (a (size 16) little)))
  ([`#(long ,a)] (reverse a)))

(defun mode
  (['none] 0)
  ([`#(short ,_)] 2)
  ([`#(long ,_)] 3))

;;; Internal: both ways

(defun type_atom
  ([0] 'beacon)
  ([1] 'data)
  ([2] 'ack)
  ([3] 'cmd)
  ([n] `#(reserved ,n)))

(defun type_num
  (['beacon] 0)
  (['data] 1)
  (['ack] 2)
  (['cmd] 3)
  ([`#(reserved ,n)] n))

(defun bit
  (['true] 1)
  (['false] 0))

(defun reverse (bin)
  (list_to_binary (lists:reverse (binary_to_list bin))))
