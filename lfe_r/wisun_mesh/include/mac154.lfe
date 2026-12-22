;;; File    : mac154.lfe (include)
;;; Purpose : The 802.15.4 frame as a record, for mac154 and its callers.
;;;
;;; Record version of the map in wisun_mesh/src/mac154.erl (v0.2.3).

;; An addr is none | #(short a) | #(long 8-bytes); long addresses are
;; in normal order (the frame carries them reversed).
;; src_pan is undefined when pan_comp is true (it equals dst_pan).
(defrecord frame
  (type 'data)          ; beacon | data | ack | cmd | #(reserved n)
  (security 'false)
  (pending 'false)
  (ack_req 'false)
  (pan_comp 'false)
  (version 0)           ; 0..3
  (seq 0)               ; byte
  (dst_pan 'undefined)  ; undefined | 16-bit PAN id
  (dst 'none)           ; addr
  (src_pan 'undefined)  ; undefined | 16-bit PAN id
  (src 'none)           ; addr
  (payload #b()))
