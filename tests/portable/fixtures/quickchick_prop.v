From QuickChick Require Import QuickChick.

Definition prop_add_comm (n m : nat) : bool := Nat.eqb (n + m) (m + n).

(* Extracts to OCaml, compiles it (needs a C toolchain on PATH), and runs it. *)
QuickCheck prop_add_comm.
