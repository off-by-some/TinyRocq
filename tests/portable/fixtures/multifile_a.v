Definition double (n : nat) : nat := n + n.

Lemma double_add n : double n = n + n.
Proof. reflexivity. Qed.
