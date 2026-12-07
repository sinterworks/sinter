(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The settings of a git configuration, as the term [git-configuration] of the
    design [changes@r1] defines it, with the key rules of [git-config].

    A key is a byte sequence: a section name, an optional subsection name, and a
    variable name, with a [.] between each two of them. Section names and
    variable names do not depend on the case of the ASCII letters [A] to [Z];
    subsection names do. So [Core.AutoCRLF] and [core.autocrlf] name one
    setting, and [remote.Up.url] and [remote.up.url] name two settings. The key
    of an entry holds no byte 0x00. *)

type t
(** The settings of one git configuration: for each key, its entries in order.
*)

val of_entries : (string * string option) list -> t
(** [of_entries entries] is the settings whose entries are [entries], in order:
    each a key and [Some value], or [None] for an entry that has no [=] and so
    no value, as [git config --list] gives the entries of all scopes. *)

val values : t -> string -> string list
(** [values settings key] is the value of each entry of [key] that has a value,
    in order. It is [[]] when [key] has no such entry. *)

val last : t -> string -> string option
(** [last settings key] is [Some value] when the last entry of [key] has the
    value [value], and [None] when [key] has no entry or its last entry has no
    value. *)

val bool : t -> string -> bool option
(** [bool settings key] is the boolean of the last entry of [key], under the
    boolean rules of [git-config]: [Some true] for an entry with no value, for
    [true], [yes], and [on] in any case of their ASCII letters, and for an
    integer other than zero; [Some false] for the empty value, for [false],
    [no], and [off] in any case, and for an integer that is zero. It is [None]
    when [key] has no entry or its last value is no boolean.

    An integer, as [git-config] reads it, is a value with these parts in order:
    optional white space (the bytes 0x09 to 0x0D and 0x20), an optional sign [+]
    or [-], digits, and an optional unit [k], [m], or [g] in either case. The
    digits are hexadecimal after [0x] or [0X], octal after a leading [0], and
    decimal otherwise. The unit multiplies the value by 1024, 1024{^ 2}, or
    1024{^ 3}. A value whose product lies outside the range from -2{^ 31} to
    2{^ 31}-1 is no integer. *)
