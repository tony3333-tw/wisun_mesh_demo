;;; File    : slip_cmd.lfe
;;; Purpose : Contiki-NG slip-radio command protocol, inside one SLIP frame.
;;;
;;; LFE reading copy of wisun_mesh/src/slip_cmd.erl (v0.2.3).
;;; See examples/slip-radio/slip-radio.c and
;;; os/services/slip-cmd/packetutils.c in contiki-ng.

(defmodule slip_cmd
  "Contiki-NG slip-radio commands. A command is one of:
    ask_mac                   ?M
    #(mac mac)                !M + 8 bytes
    #(send id attrs frame)    !S: send an 802.15.4 frame
    #(sent id status tx)      !R: the radio's answer to !S
    #(get_param type)         ?V
    #(param type value)       !V
    #(frame frame)            anything else: a received frame
  attrs is a list of #(id value): packetbuf attribute numbers
  (build-dependent; without TSCH: 6 = MAC_SEQNO, 7 = MAC_ACK,
  11 = FRAME_TYPE)."
  (export (decode 1) (encode 1)))

;;; Decoding and encoding: two tables, one clause per command

(defun decode
  "frame -> command"
  ([#"?M"] 'ask_mac)
  ([(binary #\! #\M (mac binary (size 8)))] `#(mac ,mac))
  ([(binary #\! #\S id (rest binary))]
   (let ((`#(,attrs ,frame) (attrs rest)))
     `#(send ,id ,attrs ,frame)))
  ([(binary #\! #\R id status tx)] `#(sent ,id ,status ,tx))
  ([(binary #\? #\V (type (size 16)))] `#(get_param ,type))
  ([(binary #\! #\V (type (size 16)) (value (size 16)))] `#(param ,type ,value))
  ;; Anything else is a received 802.15.4 frame.
  ([frame] `#(frame ,frame)))

(defun encode
  "command -> frame"
  (['ask_mac] #"?M")
  ([`#(mac ,mac)] (binary #\! #\M (mac binary)))
  ([`#(send ,id ,attrs ,frame)]
   (let ((attr-bin (bc ((<- `#(,a ,v) attrs)) (binary a (v (size 16))))))
     (binary #\! #\S id ((length attrs)) (attr-bin binary) (frame binary))))
  ([`#(sent ,id ,status ,tx)] (binary #\! #\R id status tx))
  ([`#(get_param ,type)] (binary #\? #\V (type (size 16))))
  ([`#(param ,type ,value)] (binary #\! #\V (type (size 16)) (value (size 16))))
  ([`#(frame ,frame)] frame))

;;; The attribute list of !S: a count, then count x (id, 16-bit value)

(defun attrs
  ([(binary count (rest binary))] (attrs count rest ())))

(defun attrs
  ([0 frame acc] `#(,(lists:reverse acc) ,frame))
  ([n (binary a (v (size 16)) (rest binary)) acc]
   (attrs (- n 1) rest (cons `#(,a ,v) acc))))
