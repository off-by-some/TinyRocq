From Interval Require Import Tactic.
Require Import Reals.
Open Scope R_scope.

Example interval_ex : 1 <= 3/2 <= 2.
Proof. interval. Qed.
