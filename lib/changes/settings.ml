(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Keys = Map.Make (String)

type t = string option list Keys.t

let normalize key =
  let parts = String.split_on_char '.' key in
  let last = List.length parts - 1 in
  String.concat "."
    (List.mapi
       (fun k part ->
         if k = 0 || k = last then String.lowercase_ascii part else part)
       parts)

let of_entries entries =
  Keys.map List.rev
    (List.fold_left
       (fun settings (key, value) ->
         Keys.update (normalize key)
           (fun found -> Some (value :: Option.value ~default:[] found))
           settings)
       Keys.empty entries)

let entries settings key =
  Option.value ~default:[] (Keys.find_opt (normalize key) settings)

let values settings key = List.filter_map Fun.id (entries settings key)

let final settings key =
  List.fold_left (fun _ entry -> Some entry) None (entries settings key)

let last settings key = Option.join (final settings key)

let is_space = function
  | ' ' | '\t' | '\n' | '\011' | '\012' | '\r' -> true
  | _ -> false

let digit base c =
  match String.index_opt "0123456789abcdef" (Char.lowercase_ascii c) with
  | Some d when d < base -> Some d
  | Some _ | None -> None

let integer value =
  let length = String.length value in
  let at k = if k < length then Some value.[k] else None in
  let rec skip k =
    match at k with Some c when is_space c -> skip (k + 1) | _ -> k
  in
  let start = skip 0 in
  let negative = at start = Some '-' in
  let first =
    match at start with Some ('-' | '+') -> start + 1 | _ -> start
  in
  let base, first =
    match (at first, at (first + 1)) with
    | Some '0', Some ('x' | 'X') -> (16, first + 2)
    | Some '0', _ -> (8, first)
    | _ -> (10, first)
  in
  let bound = if negative then 2147483648 else 2147483647 in
  let rec number k magnitude =
    match Option.bind (at k) (digit base) with
    | None -> Some (k, magnitude)
    | Some d ->
        let magnitude = (magnitude * base) + d in
        if magnitude > bound then None else number (k + 1) magnitude
  in
  match number first 0 with
  | Some (stop, magnitude) when stop > first -> (
      match String.lowercase_ascii (String.sub value stop (length - stop)) with
      | "" -> Some magnitude
      | "k" when magnitude <= bound / 1024 -> Some magnitude
      | "m" when magnitude <= bound / 1048576 -> Some magnitude
      | "g" when magnitude <= bound / 1073741824 -> Some magnitude
      | _ -> None)
  | Some _ | None -> None

let boolean value =
  match String.lowercase_ascii value with
  | "true" | "yes" | "on" -> Some true
  | "false" | "no" | "off" | "" -> Some false
  | _ -> Option.map (fun magnitude -> magnitude <> 0) (integer value)

let bool settings key =
  match final settings key with
  | None -> None
  | Some None -> Some true
  | Some (Some value) -> boolean value
