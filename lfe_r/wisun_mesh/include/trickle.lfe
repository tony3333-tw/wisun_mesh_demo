;;; File    : trickle.lfe (include)
;;; Purpose : The trickle timer as a record.
;;;
;;; Record version of the map in wisun_mesh/src/trickle.erl (v0.2.3).

(defrecord trickle
  (imin 1)              ; ms, the shortest interval
  (imax 1)              ; ms, imin doubled `doublings` times
  (i 1))                ; ms, the current interval
