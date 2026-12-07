(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The command [gen_diff_vectors] writes generated vector lines of one design,
    for a comparison with a reference model outside the test suite.

    [gen_diff_vectors --list] prints the name of each design that has a
    generator, one name on each line. It takes no other argument.
    [gen_diff_vectors DESIGN --count N --seed S -o PATH] writes [N] vector lines
    of [DESIGN] to [PATH], each line ended by a line feed, from the random state
    that the integer [S] seeds. [N] is a positive integer. The command exits
    with 0 when it succeeds. It exits with 2 and an error message when an
    argument is missing or not valid, such as a design that has no generator,
    and when it cannot open or write [PATH]. *)
