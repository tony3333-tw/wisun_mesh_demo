;;; File    : rpl_root.lfe
;;; Purpose : RPL root (RFC 6550, non-storing mode), pure functions on a
;;;           state value: no process, no timer, no radio.
;;;
;;; LFE reading copy of wisun_mesh/src/rpl_root.erl (v0.2.3).
;;; Copied in two steps: 5b state and restart, 5c received packets.

(defmodule rpl_root
  "RPL root, non-storing mode. The caller sends the packets this module
  returns, runs the trickle timer (v0.1.0c) and passes the time in
  (now-ms, milliseconds) for route lifetimes (v0.1.2a).
  After a restart, listen/1 + dis_packet/1 + start/1 bring the nodes
  that are still in the DODAG back with a new version (v0.1.2b).
  Values and choices follow Contiki-NG's native border router, as seen
  in test/captures/br_cooja_ref.pcap.
  The state is a map:
    dodag_id link_local   the root's global and link-local addresses
    instance version dtsn rank
    options               the DIO's options (dodag_config, prefix_info)
    lifetime_unit         seconds
    parents               map target -> parent, learnt from DAOs
    expires               map target -> ms or infinity
    listening heard       for the restart: listening?, highest
                          version heard (or undefined)
  An action is #(send packet) | reset_trickle."
  (export (new 1) (new 2) (dio_packet 1) (handle 2) (handle 3)
          (expire 2) (routes 1) (listen 1) (dis_packet 1) (start 1)
          (lollipop_inc 1) (lollipop_greater 2) (route 2) (parents 1)
          (dodag_id 1)))

(defmacro ALL_RPL_NODES () `(binary (#xff02 (size 16)) (0 (size 104)) #x1a))
(defmacro PREFIX () `(binary (#xfd00 (size 16)) (0 (size 48))))
(defmacro MAX_DEPTH () 64)
(defmacro INFINITE_LIFETIME () #xff)
;; Lollipop counters (RFC 6550 7.2), as in Contiki-NG's rpl-types.h.
(defmacro LOLLIPOP_CIRCULAR () 127)
(defmacro LOLLIPOP_WINDOW () 16)
(defmacro LOLLIPOP_INIT () 240)

;;; ================================================================
;;; The state

(defun new (br-mac)
  "br-mac -> state
  br-mac is the radio's MAC address: the root's addresses come from it."
  (new br-mac (map)))

(defun new
  "br-mac opts -> state
  opts: default_lifetime and lifetime_unit (seconds) for the DIO's DODAG
  configuration. The nodes use them for their DAOs, and a route lasts
  default_lifetime * lifetime_unit seconds unless refreshed. The
  defaults (30 * 60 s) are the native border router's."
  ([`#(long ,mac) opts]
   (let ((iid (iid mac))
         (lifetime (maps:get 'default_lifetime opts 30))
         (unit (maps:get 'lifetime_unit opts 60)))
     (map 'dodag_id (binary ((PREFIX) binary) (iid binary))
          'link_local (binary (#xfe80 (size 16)) (0 (size 48)) (iid binary))
          'instance 0
          'version 240
          'dtsn 240
          'rank 128
          'options (list `#(dodag_config
                            ,(map 'auth 'false
                                  'pcs 0
                                  'dio_int_doublings 8
                                  'dio_int_min 12
                                  'dio_redundancy 0
                                  'max_rank_increase 1024
                                  'min_hop_rank_increase 128
                                  'ocp 1
                                  'default_lifetime lifetime
                                  'lifetime_unit unit))
                         `#(prefix_info
                            ,(map 'prefix_len 64
                                  'on_link 'false
                                  'autonomous 'true
                                  'router_addr 'false
                                  'valid_lifetime #xffffffff
                                  'preferred_lifetime #xffffffff
                                  'prefix (binary ((PREFIX) binary) (0 (size 64))))))
          'lifetime_unit unit
          'parents (map)
          'expires (map)
          'listening 'false
          'heard 'undefined))))

(defun dodag_id
  "state -> address"
  ([(map 'dodag_id id)] id))

(defun routes
  "state -> map target -> #(parent expires-at)
  Every route with its parent and when it expires (now-ms time base, or
  infinity); a refresh shows as a later expiry (v0.2.0a)."
  ([(map 'parents parents 'expires expires)]
   (maps:map (lambda (target parent)
               `#(,parent ,(maps:get target expires 'infinity)))
             parents)))

(defun parents
  "state -> map target -> parent, as learnt from DAOs"
  ([(map 'parents parents)] parents))

(defun dio_packet (st)
  "state -> packet
  The root DIO to all RPL nodes (ff02::1a)."
  (dio_to (ALL_RPL_NODES) st))

;;; ================================================================
;;; Restart: listen, ask, then start with the right version

(defun listen (st)
  "state -> state
  Before advertising: a restarted root first asks (dis_packet/1) and
  listens. While listening it does not answer DIS, and it notes the
  highest version of our DODAG it hears in the nodes' DIOs."
  (map-update st 'listening 'true 'heard 'undefined))

(defun dis_packet
  "state -> packet
  Multicast DIS from the root's link-local address to ff02::1a: nodes
  that are in a DODAG answer with a DIO (Contiki-NG resets its trickle
  timer, rpl_process_dis)."
  ([(map 'link_local src)]
   (let ((msg (map 'type 155
                   'code 0
                   'checksum 0
                   'kind 'dis
                   'body (map 'flags 0 'options ()))))
     (packet src (ALL_RPL_NODES) () (icmpv6:encode src (ALL_RPL_NODES) msg)))))

(defun start
  "state -> state
  End of listening. If the nodes are on our version or a newer one, they
  still hold the DODAG from before the restart: move to the next version
  (a global repair, as Contiki-NG's rpl_global_repair) so that every
  node rejoins and sends a fresh DAO. If nothing was heard (a new
  network) or the nodes are older, the version stays."
  ([(= (map 'heard 'undefined) st)]
   (map-update st 'listening 'false))
  ([(= (map 'heard heard 'version ours) st)]
   (if (lollipop_greater ours heard)
     (map-update st 'listening 'false 'heard 'undefined)
     (let ((base (if (lollipop_greater heard ours) heard ours)))
       (map-update st 'listening 'false
                      'heard 'undefined
                      'version (lollipop_inc base)
                      'dtsn (LOLLIPOP_INIT))))))

;;; Lollipop counters: 128..255 count up once after a (re)start, then
;;; the counter goes round 0..127.

(defun lollipop_inc
  "v -> v + 1, lollipop style"
  ([v] (when (> v (LOLLIPOP_CIRCULAR)))
   (band (+ v 1) #xff))
  ([v]
   (band (+ v 1) (LOLLIPOP_CIRCULAR))))

(defun lollipop_greater
  "a b -> boolean
  a newer than b (Contiki-NG's rpl_lollipop_greater_than)."
  ([a b] (when (> a (LOLLIPOP_CIRCULAR)) (=< b (LOLLIPOP_CIRCULAR)))
   (> (- (+ 256 b) a) (LOLLIPOP_WINDOW)))
  ([a b]
   (orelse (andalso (> a b) (< (- a b) (LOLLIPOP_WINDOW)))
           (andalso (< a b) (> (- b a) (- (+ (LOLLIPOP_CIRCULAR) 1) (LOLLIPOP_WINDOW)))))))

;;; ================================================================
;;; Received packets: step 5c
