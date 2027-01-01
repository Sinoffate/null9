;; An example of an add-on: it answers with the typed text in capital letters.
(module
  ;; The rights that it needs. Null9 reads them from here.
  (import "null9" "typed_text" (func $typed_text (param $at i32) (param $room i32) (result i32)))
  ;; Every add-on may give an answer.
  (import "null9" "answer" (func $answer (param $at i32) (param $size i32)))
  ;; Null9 writes texts into this memory, and reads the answer from it.
  (memory (export "memory") 1)

  (func (export "run")
    (local $size i32) (local $at i32) (local $letter i32)
    (local.set $size (call $typed_text (i32.const 0) (i32.const 65536)))
    (block $done
      (loop $next
        (br_if $done (i32.eq (local.get $at) (local.get $size)))
        (local.set $letter (i32.load8_u (local.get $at)))
        (if (i32.and
              (i32.ge_u (local.get $letter) (i32.const 97))
              (i32.le_u (local.get $letter) (i32.const 122)))
          (then (i32.store8 (local.get $at) (i32.sub (local.get $letter) (i32.const 32)))))
        (local.set $at (i32.add (local.get $at) (i32.const 1)))
        (br $next)))
    (call $answer (i32.const 0) (local.get $size))))
