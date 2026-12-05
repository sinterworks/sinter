(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_identifiers

module Kinds = Set.Make (struct
  type t = Kind_word.t

  let compare a b =
    String.compare (Kind_word.to_string a) (Kind_word.to_string b)
end)

type t = Kinds.t

let of_kind_words = Kinds.of_list

let of_strings words =
  List.fold_left
    (fun acc word ->
      Option.bind acc (fun kinds ->
          Option.map
            (fun kind -> Kinds.add kind kinds)
            (Kind_word.of_string word)))
    (Some Kinds.empty) words

(* @satisfies approval#give-subject-states@r1
   A subject of approval needs approval when its kind is in the binding. *)
let needs_approval binding kind = Kinds.mem kind binding
let to_kind_words = Kinds.elements
