;;; File    : slip_codec.lfe
;;; Purpose : SLIP framing (RFC 1055) as used by Contiki-NG slip-radio.
;;;
;;; LFE reading copy of wisun_mesh/src/slip_codec.erl (v0.2.3).

(defmodule slip_codec
  "SLIP framing (RFC 1055) as used by Contiki-NG slip-radio.
  Pure functions: no processes, no sockets."
  (export (new 0) (encode 1) (decode 2)))

;;; Bytes and state

;; -define(END, 16#C0) and friends.
(defmacro END () #xC0)
(defmacro ESC () #xDB)
(defmacro ESC_END () #xDC)
(defmacro ESC_ESC () #xDD)

;; What is collected so far, and whether the last byte was ESC.
(defrecord dec
  (acc #b())
  (esc 'false))

(defun new ()
  "Fresh decoder state."
  (make-dec))

;;; Encoding

(defun encode
  "frame
  Frame one packet: END + escaped bytes + END."
  ([frame] (when (is_binary frame))
   (let ((body (bc ((<= (binary b) frame)) (binary ((escape b) binary)))))
     (binary ((END)) (body binary) ((END))))))

(defun escape
  ([(END)] (binary ((ESC)) ((ESC_END))))
  ([(ESC)] (binary ((ESC)) ((ESC_ESC))))
  ([b] (binary b)))

;;; Decoding

(defun decode (bin state)
  "bin state
  Feed any chunk of bytes from the stream. Returns #(frames state):
  the complete frames found, and the state to use next time."
  (decode bin state ()))

(defun decode
  ([#b() state frames]
   `#(,(lists:reverse frames) ,state))
  ([(binary ((END)) (rest binary)) (match-dec acc #b()) frames]
   ;; Empty frame (leading END): skip.
   (decode rest (make-dec) frames))
  ([(binary ((END)) (rest binary)) (match-dec acc acc) frames]
   (decode rest (make-dec) (cons acc frames)))
  ([(binary b (rest binary)) (match-dec esc 'true acc acc) frames]
   (decode rest (make-dec acc (binary (acc binary) ((unescape b)))) frames))
  ([(binary ((ESC)) (rest binary)) state frames]
   (decode rest (update-dec state esc 'true) frames))
  ([(binary b (rest binary)) (match-dec acc acc) frames]
   (decode rest (make-dec acc (binary (acc binary) b)) frames)))

(defun unescape
  ([(ESC_END)] (END))
  ([(ESC_ESC)] (ESC))
  ([b] b))
