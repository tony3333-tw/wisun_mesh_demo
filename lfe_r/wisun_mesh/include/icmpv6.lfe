;;; File    : icmpv6.lfe (include)
;;; Purpose : ICMPv6 messages, their RPL bodies and RPL options as
;;;           records, for icmpv6 and the RPL modules that read them.
;;;
;;; Record version of the maps in wisun_mesh/src/icmpv6.erl (v0.2.3).

;; The message. kind says which body record is in body; other keeps the
;; raw body binary.
(defrecord icmp
  (type 0)              ; byte: 128/129 echo, 155 RPL
  (code 0)              ; byte: for RPL 0 DIS, 1 DIO, 2 DAO, 3 DAO-ACK
  (checksum 0)          ; 16 bits
  (kind 'other)         ; echo_request echo_reply dis dio dao dao_ack other
  (body #b()))          ; one of the records below, or a binary

;;; Bodies

;; echo_request and echo_reply
(defrecord echo
  (id 0)                ; 16 bits
  (seq 0)               ; 16 bits
  (data #b()))

;; DIS: a node asks for a DIO.
(defrecord dis
  (flags 0)
  (options ()))

;; DIO: the root announces the DODAG.
(defrecord dio
  (instance 0)
  (version 0)
  (rank 0)              ; 16 bits; the root's is min_hop_rank_increase
  (grounded 'false)
  (mop 0)               ; mode of operation, 3 bits: 1 = non-storing
  (prf 0)               ; preference, 3 bits
  (dtsn 0)
  (flags 0)
  (dodag_id #b())       ; 16 bytes
  (options ()))

;; DAO: a node reports its parent.
(defrecord dao
  (instance 0)
  (ack_req 'false)      ; the K flag
  (flags 0)             ; 6 bits
  (seq 0)
  (dodag_id 'undefined) ; 16 bytes when the D flag is set
  (options ()))

;; DAO-ACK: the root's answer.
(defrecord dao_ack
  (instance 0)
  (seq 0)
  (status 0)            ; 0 = accepted
  (dodag_id 'undefined)
  (options ()))

;;; RPL options (RFC 6550 section 6.7)
;;; An option is one of these records, or pad1 | #(padn n) |
;;; #(type raw-value). A record is a tagged tuple, so #(dodag_config map)
;;; in the map version is just the dodag_config record here.

(defrecord dodag_config
  (auth 'false)
  (pcs 0)
  (dio_int_doublings 0)
  (dio_int_min 0)
  (dio_redundancy 0)
  (max_rank_increase 0)
  (min_hop_rank_increase 0)
  (ocp 0)               ; objective function: 0 OF0, 1 MRHOF
  (default_lifetime 0)  ; in lifetime_unit seconds
  (lifetime_unit 0))

(defrecord target
  (flags 0)
  (prefix_len 128)
  (prefix #b()))        ; the node's address (as many bytes as needed)

(defrecord transit
  (external 'false)
  (flags 0)
  (path_control 0)
  (path_seq 0)
  (path_lifetime 0)     ; 0 = remove this route
  (parent 'undefined))  ; non-storing mode: the parent's address

(defrecord prefix_info
  (prefix_len 64)
  (on_link 'false)
  (autonomous 'false)
  (router_addr 'false)
  (valid_lifetime 0)
  (preferred_lifetime 0)
  (prefix #b()))        ; 16 bytes
