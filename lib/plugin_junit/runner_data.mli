(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Runner data, as [junit#runner-data@r1] defines it: the sixteen keys that
    tell a reader how to read the JUnit XML reports of one test runner.

    A value of {!t} is always valid runner data, with the value of each key: the
    value in the map, or else the default of the key, or else no value. The
    reader compares the strings of runner data byte for byte with the names and
    the values that {!Sinter_xml} gives, so the fields that the reader compares
    with XML hold UTF-8 [string] values. *)

(** The key [anchor]. *)
type anchor = Whole  (** ["whole"] *) | Tail  (** ["tail"] *)

(** The key [prefix]. *)
type prefix =
  | No_prefix  (** ["none"] *)
  | Path_prefix  (** ["path"] *)
  | Directory_prefix  (** ["directories"] *)

(** A member of the key [path]. *)
type path_member =
  | Suites  (** ["suites"]: the names of the outer suite elements *)
  | Case_attribute of string
      (** any other member: the attribute of the case element with this name *)

(** A member of the key [file]. *)
type file_member =
  | Case_file of string  (** the attribute of the case element with this name *)
  | Suite_file of string
      (** [suite:<a>]: the attribute [a] of the innermost outer suite element
          that has it *)
  | Document_file of string
      (** [document:<a>]: the attribute [a] of the first suite element of the
          report that has it *)

(** A member of the key [recognize]. *)
type recognize_member =
  | Root_name of string  (** a member with no [@]: the name of the root *)
  | Root_attribute of { element : string; attribute : string; value : string }
      (** a member [<element>@<attribute>=<value>], split at its first [@] and
          at the first [=] after it *)

type t = private {
  path : path_member list;  (** one or more members, in array order *)
  anchor : anchor;
  prefix : prefix;
  prefix_separator : Sinter_text.Text.t option;
  suite_separator : Sinter_text.Text.t option;
  test_separator : Sinter_text.Text.t option;
  lead : Sinter_text.Text.t list;
  suite_suffixes : Sinter_text.Text.t list;
  name_suffixes : Sinter_text.Text.t list;
  placeholders : Sinter_ecma_pattern.Pattern.t list;
      (** each member [p], compiled as [^(?:p)$] with the flag [u] *)
  rewrite : (Sinter_text.Text.t * Sinter_text.Text.t) list;
  file : file_member list;
  line : string option;
  line_base : int;  (** 0 or 1 *)
  not_run : (string * string) list;
      (** each member split at its first [=]: the attribute name and the value
      *)
  recognize : recognize_member list;
}
(** Valid runner data. *)

(** Why a value gave no runner data. *)
type error =
  | Invalid of { key : string option; detail : string }
      (** the value does not meet [runner-data]: [key] is [Some k] when the key
          [k] is missing, is not a key of [runner-data], or holds a value that
          is not valid, and [None] when the value is not an object; [detail]
          says what is wrong for a person *)
  | Limit of Limit.t
      (** the check of a member of [placeholders] reached the limit
          {!Limit.Pattern_compile} *)

val of_json : Sinter_json.t -> (t, error) result
(** [of_json value] is the runner data of the map [value], a TOML table given as
    a JSON value of the same kind. It is [Error (Invalid _)] when [value] does
    not meet [runner-data]. A member [p] of [placeholders] is valid when [p]
    alone is a [Pattern] of ECMA-262 2025 with the flag [u]: [of_json] compiles
    [p] alone with at most 100 nested groups, and then [^(?:p)$] with at most
    101. A compilation that needs more nesting or more memory gives
    [Error (Limit Pattern_compile)]. *)
