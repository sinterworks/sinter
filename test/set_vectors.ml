(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_test_vectors
module Json = Sinter_json

type t = Test_vector_set.t Lazy.t

let path design =
  Filename.concat "../docs/designs" (design ^ ".test-vectors.jsonl")

let load design =
  let content = In_channel.with_open_bin (path design) In_channel.input_all in
  let fail line problem =
    failwith (Printf.sprintf "%s line %d: %s" (path design) line problem)
  in
  match Test_vector_set.read content with
  | Ok set -> set
  | Error (Unterminated line) -> fail line "no line feed ends the line"
  | Error (Not_canonical line) ->
      fail line "the line is not the canonical byte sequence of a JSON value"
  | Error (Not_vector_object line) ->
      fail line "the line is not a vector object"
  | Error (Other_schema line) ->
      fail line "the form has another schema than an earlier line of the group"

let read design : t = lazy (load design)
let set (vectors : t) = Lazy.force vectors

let vectors (vectors : t) name =
  List.filter
    (fun (vector : Test_vector_set.vector) -> vector.group = name)
    (set vectors).vectors

let text t = Json.string t

let string bytes =
  match Text.decode bytes with
  | Ok t -> Json.string t
  | Error _ -> invalid_arg "Set_vectors.string"

let integer k =
  match Json.integer k with
  | Some value -> value
  | None -> invalid_arg "Set_vectors.integer"

let object_ members =
  match
    Json.object_
      (List.map
         (fun (key, value) ->
           match Text.decode key with
           | Ok key -> (key, value)
           | Error _ -> invalid_arg "Set_vectors.object_")
         members)
  with
  | Some value -> value
  | None -> invalid_arg "Set_vectors.object_"

let print value = Json.canonical_byte_sequence value

let members = function
  | Json.Object members -> members
  | other -> Alcotest.failf "not a JSON object: %s" (print other)

let member_opt key value =
  List.find_map
    (fun (name, member) ->
      if String.equal (Text.encode name) key then Some member else None)
    (members value)

let member key value =
  match member_opt key value with
  | Some member -> member
  | None -> Alcotest.failf "no member %s in %s" key (print value)

let elements = function
  | Json.Array elements -> elements
  | other -> Alcotest.failf "not a JSON array: %s" (print other)

let to_text = function
  | Json.String t -> t
  | other -> Alcotest.failf "not a JSON string: %s" (print other)

let to_int = function
  | Json.Integer k -> k
  | other -> Alcotest.failf "not a JSON number: %s" (print other)

type answer = { result : string option; values : Json.t }
type group_test = { name : string; run : unit -> unit }

let mismatch line (vector : Test_vector_set.vector) =
  let held =
    Printf.sprintf "result %s, values %s"
      (match vector.result with Some r -> Text.encode r | None -> "-")
      (match vector.values with Some v -> print v | None -> "-")
  in
  fun gave -> Printf.sprintf "the vector of line %d holds %s; %s" line held gave

let check_vector give (line, (vector : Test_vector_set.vector)) =
  match give vector with
  | exception exn ->
      Some (mismatch line vector ("raised " ^ Printexc.to_string exn))
  | answer ->
      let result_ok =
        match vector.result with
        | None -> true
        | Some held -> answer.result = Some (Text.encode held)
      in
      let values_ok =
        match vector.values with
        | None -> true
        | Some held -> Json.equal held answer.values
      in
      if result_ok && values_ok then None
      else
        Some
          (mismatch line vector
             (Printf.sprintf "gave result %s, values %s"
                (Option.value answer.result ~default:"-")
                (print answer.values)))

let lines (vectors : t) name =
  List.filter
    (fun (_, (vector : Test_vector_set.vector)) -> vector.group = name)
    (List.mapi (fun index vector -> (index + 1, vector)) (set vectors).vectors)

let print_skips skips =
  String.concat "; "
    (List.map
       (fun (number, needs) ->
         Printf.sprintf "the vector of line %d needs %s" number
           (String.concat ", " needs))
       skips)

let group (vectors : t) ~name ~form ?(needs = []) ?(skipped = []) give =
  let run () =
    let held = lines vectors name in
    List.iter
      (fun (line, (vector : Test_vector_set.vector)) ->
        if vector.form <> form then
          Alcotest.failf "the vector of line %d of %s has the form %s, not %s"
            line name vector.form form;
        List.iter
          (fun need ->
            if not (List.mem_assoc need needs) then
              Alcotest.failf
                "the vector of line %d of %s needs %s, which is not declared \
                 in needs"
                line name need)
          vector.needs)
      held;
    match held with
    | [] -> Alcotest.failf "group %s holds no vector" name
    | held -> (
        let skips =
          List.filter_map
            (fun (line, (vector : Test_vector_set.vector)) ->
              match
                List.filter
                  (fun need -> List.assoc_opt need needs = Some false)
                  vector.needs
              with
              | [] -> None
              | unmet -> Some (line, unmet))
            held
        in
        List.iter
          (fun (line, unmet) ->
            Printf.printf
              "the vector of line %d of %s is skipped: it needs %s\n" line name
              (String.concat ", " unmet))
          skips;
        if skips <> skipped then
          Alcotest.failf "the group %s skips %s, not %s" name
            (if skips = [] then "no vector" else print_skips skips)
            (if skipped = [] then "no vector" else print_skips skipped);
        let active =
          List.filter (fun (line, _) -> not (List.mem_assoc line skips)) held
        in
        match List.filter_map (check_vector give) active with
        | [] -> ()
        | failures -> Alcotest.fail (String.concat "\n" failures))
  in
  { name; run }

let tests design groups =
  List.map
    (fun group ->
      Alcotest.test_case
        (Printf.sprintf "%s vectors of %s" design group.name)
        `Quick group.run)
    groups

let covers design (vectors : t) groups =
  Alcotest.test_case
    (Printf.sprintf "each vector group of %s has one test" design) `Quick
    (fun () ->
      Alcotest.(check (list string))
        "the groups"
        (List.sort_uniq String.compare
           (List.map
              (fun (vector : Test_vector_set.vector) -> vector.group)
              (set vectors).vectors))
        (List.sort String.compare (List.map (fun group -> group.name) groups)))
