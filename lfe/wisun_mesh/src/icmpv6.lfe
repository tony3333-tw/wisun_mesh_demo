;;; File    : icmpv6.lfe
;;; Purpose : ICMPv6 (RFC 4443) decode and encode, with RPL control
;;;           messages (RFC 6550).
;;;
;;; LFE reading copy of wisun_mesh/src/icmpv6.erl (v0.2.3).
;;; Copied in two steps: 4b decoding, 4c encoding and checksum.

(defmodule icmpv6
  "ICMPv6 with RPL. Input of decode/1 is the payload of a lowpan packet
  whose next_header is 58; encode/3 gives that payload back.
  A msg is a map:
    type code     bytes
    checksum      16 bits
    kind          echo_request | echo_reply | dis | dio | dao | dao_ack
                  | other
    body          depends on kind:
      echo_request, echo_reply   #M(id seq data)
      dis                        #M(flags options)
      dio                        #M(instance version rank grounded mop
                                    prf dtsn flags dodag_id options)
      dao                        #M(instance ack_req flags seq dodag_id
                                    options)
      dao_ack                    #M(instance seq status dodag_id options)
      other                      the raw message body (binary)
  An RPL option is pad1 | #(padn n) | #(dodag_config map)
  | #(target map) | #(transit map) | #(prefix_info map)
  | #(type raw-value)."
  (export (decode 1) (encode 1) (encode 3)
          (checksum 3) (checksum_ok 1) (final_dst 1)))

(defmacro NH_ICMPV6 () 58)

;;; ================================================================
;;; Decoding

(defun decode (bin)
  "bin -> #(ok msg) | #(error malformed)"
  (try
    `#(ok ,(do_decode bin))
    (catch
      (`#(error ,_ ,_) #(error malformed)))))

(defun do_decode
  ([(binary type code (csum (size 16)) (body binary))]
   (let ((`#(,kind ,parsed) (body type code body)))
     (map 'type type
          'code code
          'checksum csum
          'kind kind
          'body parsed))))

;; One clause per message: type 128/129 echo, 155 RPL with code
;; 0 DIS, 1 DIO, 2 DAO, 3 DAO-ACK. Any other type is kept raw.
(defun body
  ([128 0 (binary (id (size 16)) (seq (size 16)) (data binary))]
   `#(echo_request ,(map 'id id 'seq seq 'data data)))
  ([129 0 (binary (id (size 16)) (seq (size 16)) (data binary))]
   `#(echo_reply ,(map 'id id 'seq seq 'data data)))
  ([155 0 (binary flags _reserved (opts binary))]
   `#(dis ,(map 'flags flags
                'options (options opts))))
  ([155 1 (binary instance
                  version
                  (rank (size 16))
                  (g (size 1))
                  (0 (size 1))
                  (mop (size 3))
                  (prf (size 3))
                  dtsn
                  flags
                  _reserved
                  (dodag-id binary (size 16))
                  (opts binary))]
   `#(dio ,(map 'instance instance
                'version version
                'rank rank
                'grounded (=:= g 1)
                'mop mop
                'prf prf
                'dtsn dtsn
                'flags flags
                'dodag_id dodag-id
                'options (options opts))))
  ([155 2 (binary instance (k (size 1)) (d (size 1)) (flags (size 6))
                  _reserved seq (rest binary))]
   (let ((`#(,dodag-id ,opts) (dodag_id d rest)))
     `#(dao ,(map 'instance instance
                  'ack_req (=:= k 1)
                  'flags flags
                  'seq seq
                  'dodag_id dodag-id
                  'options (options opts)))))
  ([155 3 (binary instance (d (size 1)) (_ (size 7)) seq status (rest binary))]
   (let ((`#(,dodag-id ,opts) (dodag_id d rest)))
     `#(dao_ack ,(map 'instance instance
                      'seq seq
                      'status status
                      'dodag_id dodag-id
                      'options (options opts)))))
  ([type 0 _short] (when (orelse (=:= type 128) (=:= type 129)))
   ;; Echo too short for id and seq.
   (error 'malformed))
  ([155 code _short] (when (=< code 3))
   ;; RPL message too short for its fixed fields.
   (error 'malformed))
  ([_type _code body] `#(other ,body)))

;; The D flag says whether the DODAG id is in the message.
(defun dodag_id
  ([0 rest] `#(undefined ,rest))
  ([1 (binary (id binary (size 16)) (rest binary))] `#(,id ,rest)))

;;; RPL options (RFC 6550 section 6.7)

;; Type, length, value; Pad1 is the one option with no length byte.
(defun options
  ([#b()] ())
  ([(binary 0 (rest binary))] (cons 'pad1 (options rest)))
  ([(binary type len (value binary (size len)) (rest binary))]
   (cons (option type value) (options rest))))

(defun option
  ([1 value] `#(padn ,(byte_size value)))
  ([4 (binary (_flags (size 4))
              (a (size 1))
              (pcs (size 3))
              doublings
              int-min
              redundancy
              (max-rank-inc (size 16))
              (min-hop-rank-inc (size 16))
              (ocp (size 16))
              _reserved
              def-lifetime
              (lifetime-unit (size 16)))]
   `#(dodag_config ,(map 'auth (=:= a 1)
                         'pcs pcs
                         'dio_int_doublings doublings
                         'dio_int_min int-min
                         'dio_redundancy redundancy
                         'max_rank_increase max-rank-inc
                         'min_hop_rank_increase min-hop-rank-inc
                         'ocp ocp
                         'default_lifetime def-lifetime
                         'lifetime_unit lifetime-unit)))
  ([5 (binary flags prefix-len (prefix binary))]
   `#(target ,(map 'flags flags
                   'prefix_len prefix-len
                   'prefix prefix)))
  ([6 (binary (e (size 1)) (flags (size 7)) path-control path-seq path-lifetime
              (parent binary))]
   `#(transit ,(map 'external (=:= e 1)
                    'flags flags
                    'path_control path-control
                    'path_seq path-seq
                    'path_lifetime path-lifetime
                    'parent (parent parent))))
  ([8 (binary prefix-len
              (l (size 1))
              (a (size 1))
              (r (size 1))
              (_ (size 5))
              (valid (size 32))
              (preferred (size 32))
              (_reserved (size 32))
              (prefix binary (size 16)))]
   `#(prefix_info ,(map 'prefix_len prefix-len
                        'on_link (=:= l 1)
                        'autonomous (=:= a 1)
                        'router_addr (=:= r 1)
                        'valid_lifetime valid
                        'preferred_lifetime preferred
                        'prefix prefix)))
  ([type value] `#(,type ,value)))

;; Non-storing mode carries the parent address; storing mode does not.
(defun parent
  ([#b()] 'undefined)
  ([(binary (addr binary (size 16)))] addr))

;;; ================================================================
;;; Encoding and checksum: step 4c
