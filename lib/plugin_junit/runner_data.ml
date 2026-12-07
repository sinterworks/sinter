(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Decode = Sinter_json.Decode
module Pattern = Sinter_ecma_pattern.Pattern

type anchor = Whole | Tail
type prefix = No_prefix | Path_prefix | Directory_prefix
type path_member = Suites | Case_attribute of string

type file_member =
  | Case_file of string
  | Suite_file of string
  | Document_file of string

type recognize_member =
  | Root_name of string
  | Root_attribute of { element : string; attribute : string; value : string }

type t = {
  path : path_member list;
  anchor : anchor;
  prefix : prefix;
  prefix_separator : Text.t option;
  suite_separator : Text.t option;
  test_separator : Text.t option;
  lead : Text.t list;
  suite_suffixes : Text.t list;
  name_suffixes : Text.t list;
  placeholders : Pattern.t list;
  rewrite : (Text.t * Text.t) list;
  file : file_member list;
  line : string option;
  line_base : int;
  not_run : (string * string) list;
  recognize : recognize_member list;
}

type error =
  | Invalid of { key : string option; detail : string }
  | Limit of Limit.t

let word choices =
  Decode.check
    (fun t ->
      Option.to_result ~none:"the value is not one of the allowed strings"
        (List.assoc_opt (Text.encode t) choices))
    Decode.string

let bytes = Decode.map Text.encode Decode.string
let texts = Decode.array Decode.string
let path_member = function "suites" -> Suites | name -> Case_attribute name

let path =
  Decode.check
    (function
      | [] -> Error "the array is empty"
      | members -> Ok (List.map path_member members))
    (Decode.array bytes)

let after_prefix prefix s =
  let n = String.length prefix in
  if String.starts_with ~prefix s then
    Some (String.sub s n (String.length s - n))
  else None

let file_member s =
  match (after_prefix "suite:" s, after_prefix "document:" s) with
  | Some a, _ -> Suite_file a
  | None, Some a -> Document_file a
  | None, None -> Case_file s

let split_at c s =
  match String.index_opt s c with
  | Some i ->
      Some (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))
  | None -> None

let not_run_member =
  Decode.check
    (fun s ->
      Option.to_result ~none:"the string holds no \"=\"" (split_at '=' s))
    bytes

let recognize_member =
  Decode.check
    (fun s ->
      match split_at '@' s with
      | None -> Ok (Root_name s)
      | Some (element, rest) -> (
          match split_at '=' rest with
          | Some (attribute, value) ->
              Ok (Root_attribute { element; attribute; value })
          | None -> Error "the string holds no \"=\" after its first \"@\""))
    bytes

let pair =
  Decode.check
    (function
      | [ a; b ] -> Ok (a, b)
      | _ -> Error "the array does not hold exactly two strings")
    texts

let line_base =
  Decode.check
    (fun n ->
      if n = 0 || n = 1 then Ok n else Error "the integer is neither 0 nor 1")
    Decode.integer

type raw = {
  r_path : path_member list;
  r_anchor : anchor option;
  r_prefix : prefix option;
  r_prefix_separator : Text.t option;
  r_suite_separator : Text.t option;
  r_test_separator : Text.t option;
  r_lead : Text.t list option;
  r_suite_suffixes : Text.t list option;
  r_name_suffixes : Text.t list option;
  r_placeholders : Text.t list option;
  r_rewrite : (Text.t * Text.t) list option;
  r_file : file_member list option;
  r_line : string option;
  r_line_base : int option;
  r_not_run : (string * string) list option;
  r_recognize : recognize_member list option;
}

let decoder =
  let open Decode in
  object_
    (let+ r_path = required "path" path
     and+ r_anchor =
       optional "anchor" (word [ ("whole", Whole); ("tail", Tail) ])
     and+ r_prefix =
       optional "prefix"
         (word
            [
              ("none", No_prefix);
              ("path", Path_prefix);
              ("directories", Directory_prefix);
            ])
     and+ r_prefix_separator = optional "prefix-separator" string
     and+ r_suite_separator = optional "suite-separator" string
     and+ r_test_separator = optional "test-separator" string
     and+ r_lead = optional "lead" texts
     and+ r_suite_suffixes = optional "suite-suffixes" texts
     and+ r_name_suffixes = optional "name-suffixes" texts
     and+ r_placeholders = optional "placeholders" texts
     and+ r_rewrite = optional "rewrite" (array pair)
     and+ r_file = optional "file" (array (map file_member bytes))
     and+ r_line = optional "line" bytes
     and+ r_line_base = optional "line-base" line_base
     and+ r_not_run = optional "not-run" (array not_run_member)
     and+ r_recognize = optional "recognize" (array recognize_member) in
     {
       r_path;
       r_anchor;
       r_prefix;
       r_prefix_separator;
       r_suite_separator;
       r_test_separator;
       r_lead;
       r_suite_suffixes;
       r_name_suffixes;
       r_placeholders;
       r_rewrite;
       r_file;
       r_line;
       r_line_base;
       r_not_run;
       r_recognize;
     })

let invalid_of (e : Decode.error) =
  let key =
    match (e.at, e.problem) with
    | Decode.Key k :: _, _ | _, (Decode.Unexpected_key k | Decode.Missing_key k)
      ->
        Some (Text.encode k)
    | _ -> None
  in
  Invalid { key; detail = Decode.error_message e }

let compile_error = function
  | Pattern.Not_valid message ->
      Invalid
        {
          key = Some "placeholders";
          detail = "a member is not a valid pattern: " ^ message;
        }
  | Pattern.Too_deep | Pattern.Too_large -> Limit Limit.Pattern_compile

let compile p =
  match Pattern.compile ~depth:Pattern.default_depth p with
  | Error e -> Error (compile_error e)
  | Ok _ ->
      Result.map_error compile_error
        (Pattern.compile
           ~depth:(Pattern.default_depth + 1)
           (Text.concat [ Code_points.text "^(?:"; p; Code_points.text ")$" ]))

let compile_all ps =
  List.fold_left
    (fun acc p ->
      Result.bind acc (fun compiled ->
          Result.map (fun c -> c :: compiled) (compile p)))
    (Ok []) ps
  |> Result.map List.rev

let of_raw r placeholders =
  let list = Option.value ~default:[] in
  {
    path = r.r_path;
    anchor = Option.value ~default:Whole r.r_anchor;
    prefix = Option.value ~default:No_prefix r.r_prefix;
    prefix_separator = r.r_prefix_separator;
    suite_separator = r.r_suite_separator;
    test_separator = r.r_test_separator;
    lead = list r.r_lead;
    suite_suffixes = list r.r_suite_suffixes;
    name_suffixes = list r.r_name_suffixes;
    placeholders;
    rewrite = list r.r_rewrite;
    file = list r.r_file;
    line = r.r_line;
    line_base = Option.value ~default:1 r.r_line_base;
    not_run = list r.r_not_run;
    recognize = list r.r_recognize;
  }

(* @satisfies junit#recognize-junit-reports@r1
   @satisfies junit#read-report-file@r1
   The function decodes every key of the runner data with its default, and it
   compiles each placeholder alone and inside "^(?:" and ")$" under the limits
   of the pattern library. It gives the key of the first invalid value. *)
let of_json value =
  match Decode.run decoder value with
  | Error e -> Error (invalid_of e)
  | Ok raw ->
      Result.map (of_raw raw)
        (compile_all (Option.value ~default:[] raw.r_placeholders))
