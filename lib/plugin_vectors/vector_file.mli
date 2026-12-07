(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** One vector file of a tree ([vectors#vector-file@r1]), read as a test-vector
    set ([data-forms#test-vector-set@r1]), with the form pin, the form slice,
    and the form position of each of its vector lines
    ([vectors#form-pin-target@r1]). *)

type pin = private {
  line : int;  (** the 1-based number of the vector line *)
  part : Sinter_text.Text.t;  (** the schema part name of the form pin *)
  label : Sinter_text.Text.t;  (** the schema label of the form pin *)
  location : Sinter_findings.Location.t;
      (** the slice location of the form slice in the text of the file, which
          holds the slice *)
  subject : Sinter_findings.Subject.t;
      (** the position subject of the form position *)
}
(** The form pin of one vector line. *)

(** The content of a vector file. *)
type content =
  | Vector_set of { lines : int; pins : pin list }
      (** a test-vector set of [lines] vector lines, with the pin of each line
          in line order *)
  | Not_a_vector_set  (** content that is not a test-vector set *)

type t = private {
  path : Sinter_paths.Path.t;  (** the valid path of the file *)
  content : content;  (** the content of the file *)
}
(** A vector file. *)

val read : Sinter_paths.Path.t -> string option -> t
(** [read path bytes] is the file at [path] whose content is [bytes]. [None]
    stands for a file whose bytes are not available, such as a symbolic link or
    a file that is not a regular file, and gives [Not_a_vector_set]. A byte
    sequence that {!Sinter_test_vectors.Test_vector_set.read} rejects gives
    [Not_a_vector_set].

    The form slice of vector line [n] starts at the boundary 9 code points after
    the start of line [n], which is column 10 of the line, and holds the text of
    the form pin. Slice boundaries count code points from the start of the file.
    The value holds no bytes of the file. [read] never raises. *)
