From Equations Require Import Equations.

Equations add (n m : nat) : nat :=
  add O m := m;
  add (S n) m := S (add n m).
