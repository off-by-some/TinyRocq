From mathcomp Require Import all_ssreflect.
From mathcomp.zify Require Import zify.

Example zify_ex (n m : nat) : (n + m == m + n).
Proof. lia. Qed.
