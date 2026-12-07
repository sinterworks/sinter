(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The check-in conversion of a regular file of a working tree: the blob that
    git would store for the file under the end-of-line conversion of
    [gitattributes], or the fact that a clean filter applies.

    The conversion runs no program. When the attribute [filter] of the file
    names a driver whose filter applies, the conversion gives {!Clean_filter}
    and computes no blob. As in [git], the last entry with a value of
    [filter.<driver>.process] in the git configuration decides whether the
    filter applies: it applies when that value is not empty. When
    [filter.<driver>.process] has no entry with a value, the last entry with a
    value of [filter.<driver>.clean] decides in the same way. So an empty value
    in a later scope turns off a filter that an earlier scope sets. The
    conversion does not apply the attributes [ident] and
    [working-tree-encoding]. *)

type attributes
(** The lines of one or more [gitattributes] files, each with the byte path of
    the directory against which its patterns match. *)

val attributes_of_content : base:string -> string -> attributes
(** [attributes_of_content ~base content] is the lines of a [gitattributes] file
    whose content is [content]. [base] is the byte path of the directory that
    holds a [.gitattributes] file, and the empty byte sequence for the root
    directory, for the file [info/attributes], and for the global and the system
    attributes files. A leading U+FEFF is in no line.

    Under the rules of [gitattributes], each line that is not blank and does not
    start with [#] holds a pattern and a list of attributes, separated by
    spaces, horizontal tabs, or carriage returns. A pattern that starts with a
    double quote is quoted in the C style of [git]. Its escapes are a backslash
    followed by [a], [b], [f], [n], [r], [t], [v], a backslash, or a double
    quote, and a backslash followed by three octal digits whose first digit is
    [0] to [3]. A second double quote ends the pattern. When the quoted form
    holds another escape or has no closing double quote, the pattern is the
    bytes up to the first blank, the double quote included, as [git] reads it.
    Each attribute is [name] (set), [-name] (unset), [!name] (unspecified), or
    [name=value]. A line whose pattern is [[attr]name] defines the macro [name]
    when [base] is empty, and does nothing otherwise. A pattern that starts with
    [!] or ends with [/] matches no file. The patterns follow the rules of
    {!Ignore.of_content}. The macro [binary] stands for [-diff -merge -text]. *)

val stack : attributes list -> attributes
(** [stack sources] is the lines of [sources], each element at a higher
    precedence than the elements before it. The order of precedence of
    [gitattributes] from the lowest: the system file, the global file, the
    [.gitattributes] file of the root directory, the [.gitattributes] file of
    each directory below it on the way to the file, and [info/attributes]. *)

(** The result of a check-in conversion. *)
type outcome =
  | Converted of string  (** the blob that git would store *)
  | Clean_filter
      (** a clean filter applies, so the conversion computes no blob; the
          content counts as matching its index blob *)

val convert :
  Settings.t ->
  attributes ->
  path:string ->
  index_has_cr:(unit -> (bool, 'e) result) ->
  string ->
  (outcome, 'e) result
(** [convert settings attributes ~path ~index_has_cr content] is the check-in
    conversion of the regular file at the byte path [path] whose bytes are
    [content]. For each attribute, the line of the highest precedence that
    matches [path] and names the attribute decides its state, and a line names
    the attributes of each macro that it sets. When [core.ignoreCase] is true, a
    pattern also matches a byte path that differs only in the case of the ASCII
    letters [A] to [Z].

    The attribute [text] counts as unspecified when no line names it, when the
    deciding line gives it the state unspecified, and when that line gives it a
    value other than [auto]. The end-of-line conversion removes each U+000D
    right before a U+000A. It applies:

    - always, when the attribute [text] is set, when [text] is unspecified and
      [eol] is [lf] or [crlf], and when the legacy attribute [crlf] is set or is
      [input] and [text] is unspecified;
    - never, when [text] is unset (as [binary] unsets it), when the legacy
      attribute [crlf] is unset and [text] is unspecified, and in every case
      that no other item names;
    - after a test, when [text] is [auto], or when [text] is unspecified, [eol]
      is neither [lf] nor [crlf], and [core.autocrlf] is true or is [input] in
      any case of its ASCII letters. The conversion then applies unless
      [content] is binary or [index_has_cr ()] gives [Ok true], for an index
      blob that holds a U+000D. [content] is binary when it holds a U+000D that
      no U+000A follows, or a byte 0x00, or when its count of non-printable
      bytes is greater than its count of printable bytes divided by 128 and
      rounded down. The bytes 0x08, 0x09, 0x1B, 0x0C, 0x20 to 0x7E, and 0x80 to
      0xFF are printable; a U+000A and each U+000D right before a U+000A are
      neither printable nor non-printable; each other byte is non-printable,
      except a byte 0x1A at the end of [content], which does not count.

    [index_has_cr] runs only for that test, and only when [content] is not
    binary and holds a U+000D. Its [Error e] is the result. *)
