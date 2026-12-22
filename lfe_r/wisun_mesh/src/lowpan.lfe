;;; File    : lowpan.lfe
;;; Purpose : 6LoWPAN IPHC (RFC 6282) decode and encode: IPHC header,
;;;           extension header NHC, UDP NHC. No fragments yet.
;;;
;;; Record version of wisun_mesh/src/lowpan.erl (v0.2.3): the packet is
;;; the record `packet` (include/lowpan.lfe) instead of a map. The
;;; contexts stay a map: they are a lookup table (context id -> prefix),
;;; not a thing with fixed fields. The real code and lfe/ use maps for
;;; both.

(defmodule lowpan
  "6LoWPAN IPHC. encode/3 makes the same choices as Contiki-NG's
  sicslowpan, so (encode (decode frame)) gives back the same bytes.
  A packet is a `packet` record (include/lowpan.lfe).
  Extension headers are returned raw."
  (export (decode 3) (decode 4) (encode 3) (encode 4)
          (default_contexts 0)))

(include-file "../include/lowpan.lfe")

(defun default_contexts ()
  "Context 0 = fd00::/64 (Contiki-NG UIP_DS6_DEFAULT_PREFIX)."
  (map 0 (binary (#xfd00 (size 16)) (0 (size 48)))))

;;; Decoding

(defun decode (payload mac-src mac-dst)
  "payload mac-src mac-dst -> #(ok packet) | #(error reason)
  mac-src and mac-dst are mac154 addrs; they fill in elided addresses."
  (decode payload mac-src mac-dst (default_contexts)))

(defun decode
  ([(= (binary (#b011 (size 3)) (_ bitstring)) payload) mac-src mac-dst ctx]
   (try
     `#(ok ,(iphc payload mac-src mac-dst ctx))
     (catch
       (`#(error ,_ ,_) #(error malformed)))))
  ([(binary dispatch (_ binary)) _mac-src _mac-dst _ctx]
   `#(error #(unsupported_dispatch ,dispatch)))
  ([#b() _mac-src _mac-dst _ctx]
   #(error malformed)))

;;; IPHC header

;; Two bytes of flags, then the inline fields in this order:
;; context ids, traffic class + flow label, next header, hop limit,
;; source, destination, then the next headers (NHC).
(defun iphc
  ([(binary (#b011 (size 3)) (tf (size 2)) (nh (size 1)) (hlim (size 2))
            (cid (size 1)) (sac (size 1)) (sam (size 2))
            (m (size 1)) (dac (size 1)) (dam (size 2))
            (r0 binary))
    mac-src mac-dst ctx]
   (let* ((`#(,sci ,dci ,r1) (cid cid r0))
          (`#(,tc ,fl ,r2) (tf tf r1))
          (`#(,next0 ,r3) (inline_nh nh r2))
          (`#(,hop ,r4) (hlim hlim r3))
          (`#(,src ,r5) (src_addr sac sam (prefix sac sci ctx) mac-src r4))
          (`#(,dst ,r6) (dst_addr m dac dam (prefix dac dci ctx) mac-dst r5))
          (`#(,ext ,next ,payload) (nhc next0 r6 ())))
     (make-packet traffic_class tc
                  flow_label fl
                  hop_limit hop
                  src src
                  dst dst
                  ext ext
                  next_header next
                  payload payload))))

(defun cid
  ([0 r] `#(0 0 ,r))
  ([1 (binary (s (size 4)) (d (size 4)) (r binary))] `#(,s ,d ,r)))

;; Inline order is ECN then DSCP; traffic class is DSCP then ECN.
(defun tf
  ([0 (binary (ecn (size 2)) (dscp (size 6)) (_ (size 4)) (fl (size 20)) (r binary))]
   `#(,(bor (bsl dscp 2) ecn) ,fl ,r))
  ([1 (binary (ecn (size 2)) (_ (size 2)) (fl (size 20)) (r binary))]
   `#(,ecn ,fl ,r))
  ([2 (binary (ecn (size 2)) (dscp (size 6)) (r binary))]
   `#(,(bor (bsl dscp 2) ecn) 0 ,r))
  ([3 r] `#(0 0 ,r)))

(defun inline_nh
  ([0 (binary n (r binary))] `#(,n ,r))
  ([1 r] `#(compressed ,r)))

(defun hlim
  ([0 (binary h (r binary))] `#(,h ,r))
  ([1 r] `#(1 ,r))
  ([2 r] `#(64 ,r))
  ([3 r] `#(255 ,r)))

(defun prefix
  ([0 _n _ctx] (binary (#xfe80 (size 16)) (0 (size 48))))
  ([1 n ctx] (maps:get n ctx)))

;;; Addresses

(defun src_addr
  ([0 0 _p _mac (binary (a binary (size 16)) (r binary))] `#(,a ,r))
  ;; The unspecified address ::.
  ([1 0 _p _mac r] `#(,(binary (0 (size 128))) ,r))
  ([_ac am p mac r] (unicast am p mac r)))

;; m dac dam: multicast?, context?, address mode.
(defun dst_addr
  ([0 0 0 _p _mac (binary (a binary (size 16)) (r binary))] `#(,a ,r))
  ([0 1 0 _p _mac _r] (error 'reserved))
  ([0 _dac am p mac r] (unicast am p mac r))
  ([1 0 0 _p _mac (binary (a binary (size 16)) (r binary))] `#(,a ,r))
  ;; ffXX::00XX:XXXX:XXXX
  ([1 0 1 _p _mac (binary f (b binary (size 5)) (r binary))]
   `#(,(binary #xff f (0 (size 72)) (b binary)) ,r))
  ;; ffXX::00XX:XXXX
  ([1 0 2 _p _mac (binary f (b binary (size 3)) (r binary))]
   `#(,(binary #xff f (0 (size 88)) (b binary)) ,r))
  ;; ff02::00XX
  ([1 0 3 _p _mac (binary b (r binary))]
   `#(,(binary (#xff02 (size 16)) (0 (size 104)) b) ,r)))

;; Prefix p (8 bytes) + interface id: inline 8 bytes, inline 16 bits,
;; or none inline (made from the MAC address).
(defun unicast
  ([1 p _mac (binary (i binary (size 8)) (r binary))]
   `#(,(binary (p binary) (i binary)) ,r))
  ([2 p _mac (binary (s (size 16)) (r binary))]
   `#(,(binary (p binary) 0 0 0 #xff #xfe 0 (s (size 16))) ,r))
  ([3 p mac r]
   `#(,(binary (p binary) ((iid mac) binary)) ,r)))

;; Interface id from the MAC address (flip the U/L bit for long ones).
(defun iid
  ([`#(long ,(binary b0 (rest binary (size 7))))]
   (binary ((bxor b0 2)) (rest binary)))
  ([`#(short ,s)]
   (binary 0 0 0 #xff #xfe 0 (s (size 16)))))

;;; Extension header NHC (kept raw), then UDP NHC

(defun nhc
  (['compressed (binary (#b1110 (size 4)) (eid (size 3)) (nh (size 1)) (r0 binary)) acc]
   (let* ((`#(,next ,r1) (inline_nh nh r0))
          ((binary len (data binary (size len)) (r2 binary)) r1))
     (nhc next r2 (cons `#(,(ext_name eid) ,data) acc))))
  (['compressed (binary (#b11110 (size 5)) (c (size 1)) (p (size 2)) (r0 binary)) acc]
   ;; UDP NHC (RFC 6282 section 4.3): rebuilt as a plain UDP header,
   ;; so the payload is a whole UDP datagram (see udp:decode/1).
   (let* ((`#(,src-port ,dst-port ,r1) (udp_ports p r0))
          (`#(,csum ,data) (udp_checksum c r1))
          (len (+ 8 (byte_size data))))
     `#(,(lists:reverse acc)
        17
        ,(binary (src-port (size 16)) (dst-port (size 16))
                 (len (size 16)) (csum (size 16)) (data binary)))))
  ([next r acc] (when (is_integer next))
   `#(,(lists:reverse acc) ,next ,r)))

(defun ext_name
  ([0] 'hop_by_hop)
  ([1] 'routing)
  ([2] 'fragment)
  ([3] 'dest_opts)
  ([4] 'mobility)
  ([7] 'ipv6)
  ([n] `#(ext ,n)))

;;; UDP NHC fields

(defun udp_ports
  ([0 (binary (src (size 16)) (dst (size 16)) (r binary))] `#(,src ,dst ,r))
  ([1 (binary (src (size 16)) (dst (size 8)) (r binary))] `#(,src ,(+ #xf000 dst) ,r))
  ([2 (binary (src (size 8)) (dst (size 16)) (r binary))] `#(,(+ #xf000 src) ,dst ,r))
  ([3 (binary (src (size 4)) (dst (size 4)) (r binary))]
   `#(,(+ #xf0b0 src) ,(+ #xf0b0 dst) ,r)))

;; An elided checksum (c = 1) would have to be worked out from the
;; upper layer; Contiki-NG never elides it, so it is not supported.
(defun udp_checksum
  ([0 (binary (csum (size 16)) (r binary))] `#(,csum ,r))
  ([1 _r] (error 'udp_checksum_elided)))

;;; ================================================================
;;; Encoding

(defun encode (packet mac-src mac-dst)
  "packet mac-src mac-dst -> payload
  The 802.15.4 payload for packet, eliding what mac-src and mac-dst
  make known."
  (encode packet mac-src mac-dst (default_contexts)))

(defun encode
  ([(match-packet traffic_class tc flow_label fl hop_limit hop
                  src src dst dst ext ext next_header next payload payload)
    mac-src mac-dst ctx]
   (let* ((`#(,tf ,tf-bits) (enc_tf tc fl))
          (nh (if (orelse (=/= ext ()) (=:= next 17)) 1 0))
          (next-bits (case nh
                       (0 (binary next))
                       (1 #b())))
          (`#(,hlim ,hop-bits) (enc_hlim hop))
          (`#(,sac ,sam ,sci ,src-bits) (enc_src src mac-src ctx))
          (`#(,m ,dac ,dam ,dci ,dst-bits) (enc_dst dst mac-dst ctx))
          (`#(,cid ,cid-bits) (enc_cid sac sam sci m dac dci)))
     (binary (#b011 (size 3)) (tf (size 2)) (nh (size 1)) (hlim (size 2))
             (cid (size 1)) (sac (size 1)) (sam (size 2))
             (m (size 1)) (dac (size 1)) (dam (size 2))
             (cid-bits binary)
             (tf-bits binary)
             (next-bits binary)
             (hop-bits binary)
             (src-bits binary)
             (dst-bits binary)
             ((enc_nhc ext next payload) binary)))))

;; Traffic class is DSCP then ECN; inline order is ECN then DSCP.
(defun enc_tf
  ([0 0] #(3 #b()))
  ([tc 0]
   `#(2 ,(binary ((band tc 3) (size 2)) ((bsr tc 2) (size 6)))))
  ([tc fl] (when (=:= (bsr tc 2) 0))
   `#(1 ,(binary (tc (size 2)) (0 (size 2)) (fl (size 20)))))
  ([tc fl]
   `#(0 ,(binary ((band tc 3) (size 2)) ((bsr tc 2) (size 6))
                 (0 (size 4)) (fl (size 20))))))

(defun enc_hlim
  ([1] #(1 #b()))
  ([64] #(2 #b()))
  ([255] #(3 #b()))
  ([hop] `#(0 ,(binary hop))))

;; -> #(sac sam context-id inline-bits)
(defun enc_src
  ;; The unspecified address ::.
  ([(binary (0 (size 128))) _mac _ctx] #(1 0 0 #b()))
  ([addr mac ctx] (enc_unicast addr mac ctx)))

;; -> #(m dac dam context-id inline-bits)
(defun enc_dst
  ([(= (binary #xff (_ binary)) addr) _mac _ctx]
   (let ((`#(,dam ,bits) (enc_mcast addr)))
     `#(1 0 ,dam 0 ,bits)))
  ([addr mac ctx]
   (let ((`#(,dac ,dam ,dci ,bits) (enc_unicast addr mac ctx)))
     `#(0 ,dac ,dam ,dci ,bits))))

(defun enc_unicast
  ([(= (binary (prefix binary (size 8)) (iid binary (size 8))) addr) mac ctx]
   (case (prefix_ctx prefix ctx)
     ('link_local
      (let ((`#(,am ,bits) (enc_iid iid mac)))
        `#(0 ,am 0 ,bits)))
     (`#(ctx ,n)
      (let ((`#(,am ,bits) (enc_iid iid mac)))
        `#(1 ,am ,n ,bits)))
     ('none
      `#(0 0 0 ,addr)))))

(defun prefix_ctx
  ([(binary (#xfe80 (size 16)) (0 (size 48))) _ctx] 'link_local)
  ([prefix ctx]
   (case (lists:sort (lc ((<- `#(,n ,p) (when (=:= p prefix)) (maps:to_list ctx))) n))
     ((cons n _) `#(ctx ,n))
     (() 'none))))

;; Elide the interface id when the MAC address gives the same one.
(defun enc_iid (iid mac)
  (case (iid mac)
    (made (when (=:= made iid)) #(3 #b()))
    (_ (enc_iid_inline iid))))

(defun enc_iid_inline
  ([(binary 0 0 0 #xff #xfe 0 (s (size 16)))] `#(2 ,(binary (s (size 16)))))
  ([iid] `#(1 ,iid)))

(defun enc_mcast
  ;; ff02::00XX
  ([(binary (#xff02 (size 16)) (0 (size 104)) b)] `#(3 ,(binary b)))
  ;; ffXX::00XX:XXXX
  ([(binary #xff f (0 (size 88)) (b binary (size 3)))] `#(2 ,(binary f (b binary))))
  ;; ffXX::00XX:XXXX:XXXX
  ([(binary #xff f (0 (size 72)) (b binary (size 5)))] `#(1 ,(binary f (b binary))))
  ([addr] `#(0 ,addr)))

;; The context byte is sent whenever a context is used (as Contiki-NG
;; does).
(defun enc_cid (sac sam sci m dac dci)
  (if (orelse (andalso (=:= sac 1) (=/= sam 0))
              (andalso (=:= m 0) (=:= dac 1)))
    `#(1 ,(binary (sci (size 4)) (dci (size 4))))
    #(0 #b())))

;;; NHC: extension headers, then UDP (or the payload inline)

(defun enc_nhc
  ([() 17 (binary (src-port (size 16)) (dst-port (size 16))
                  (_len (size 16)) (csum (size 16)) (data binary))]
   (binary ((enc_udp_ports src-port dst-port) binary)
           (csum (size 16))
           (data binary)))
  ([() _next payload] payload)
  ([(cons `#(,name ,data) rest) next payload]
   (let ((`#(,nh ,inline) (if (orelse (=/= rest ()) (=:= next 17))
                            #(1 #b())
                            `#(0 ,(binary next)))))
     (binary (#b1110 (size 4))
             ((ext_id name) (size 3))
             (nh (size 1))
             (inline binary)
             ((byte_size data))
             (data binary)
             ((enc_nhc rest next payload) binary)))))

(defun ext_id
  (['hop_by_hop] 0)
  (['routing] 1)
  (['fragment] 2)
  (['dest_opts] 3)
  (['mobility] 4)
  (['ipv6] 7)
  ([`#(ext ,n)] n))

;; UDP NHC, checksum always inline (c = 0).
(defun enc_udp_ports
  ([s d] (when (=:= (band s #xfff0) #xf0b0) (=:= (band d #xfff0) #xf0b0))
   (binary (#b11110 (size 5)) (0 (size 1)) (3 (size 2))
           ((band s 15) (size 4)) ((band d 15) (size 4))))
  ([s d] (when (=:= (band d #xff00) #xf000))
   (binary (#b11110 (size 5)) (0 (size 1)) (1 (size 2))
           (s (size 16)) ((band d #xff))))
  ([s d] (when (=:= (band s #xff00) #xf000))
   (binary (#b11110 (size 5)) (0 (size 1)) (2 (size 2))
           ((band s #xff)) (d (size 16))))
  ([s d]
   (binary (#b11110 (size 5)) (0 (size 1)) (0 (size 2))
           (s (size 16)) (d (size 16)))))
