;;; File    : trickle.lfe
;;; Purpose : Trickle timer (RFC 6206) as pure functions.
;;;
;;; LFE reading copy of wisun_mesh/src/trickle.erl (v0.2.3).

(defmodule trickle
  "Trickle timer as pure functions. The caller keeps the clock: at the
  start of each interval it waits fire_at/2 ms, sends, waits until
  interval/1 ms, then calls next/1.
  Redundancy k = 0 (as in the root's DIO config): never suppress.
  A timer is a map: imin imax i, all in ms."
  (export (new 2) (interval 1) (fire_at 2) (next 1) (reset 1)))

(defun new (imin-ms doublings)
  "imin-ms doublings -> timer
  imin-ms: the shortest interval; doublings: how often it may double."
  (map 'imin imin-ms
       'imax (bsl imin-ms doublings)
       'i imin-ms))

(defun interval
  "timer -> ms"
  ([(map 'i i)] i))

(defun fire_at
  "timer u -> ms
  When to send in this interval: in [I/2, I); u is a random in [0, 1)."
  ([(map 'i i) u]
   (let ((half (div i 2)))
     (+ half (trunc (* u (- i half)))))))

(defun next
  "timer -> timer
  The next interval: twice as long, up to imax."
  ([(= (map 'i i 'imax imax) t)]
   (map-update t 'i (min (* 2 i) imax))))

(defun reset
  "timer -> timer
  Back to imin (inconsistency, e.g. a multicast DIS)."
  ([(= (map 'imin imin) t)]
   (map-update t 'i imin)))
