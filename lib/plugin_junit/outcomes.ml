(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Int_set = Set.Make (Int)
module String_map = Map.Make (String)
module Int_map = Map.Make (Int)

module Pair_map = Map.Make (struct
  type t = int * int

  let compare = compare
end)

type outcome = Passed | Failed | Not_run

type test = {
  path : Sinter_paths.Path.t;
  name : Sinter_json.t;
  suite : bool;
  enclosing : int list;
}

type report_result = {
  name : Text.t;
  status : Status.t;
  file : Text.t option;
  links : int list;
}

type reading = Unreadable | Bound of report_result list
type report = { hash : Sinter_hashes.Hash.t; reading : reading }
type triple = { report : int; result : int; test : int }
type import = { reports : report list; narrowing : triple list }

type contributing = {
  report_number : int;
  report : Sinter_hashes.Hash.t;
  n : int;
  name : Text.t;
  status : Status.t;
}

type source = {
  files : (Sinter_hashes.Hash.t * bool) list;
  outcome : outcome;
  narrowing : triple list;
  results : contributing list;
}

type per_test = { outcome : outcome; ambiguous : bool; sources : source list }
type evaluation = { imports : int; tests : per_test array }
type error = Invalid_narrowing of { import : int }

type numbered = {
  report_number : int;
  hash : Sinter_hashes.Hash.t;
  n : int;
  result : report_result;
}

type context = {
  tests : test array;
  classes : int array;
  enclosed : Int_set.t array;
}

let outcome_to_string = function
  | Passed -> "passed"
  | Failed -> "failed"
  | Not_run -> "not run"

let check_position tests i =
  if i < 0 || i >= Array.length tests then
    invalid_arg "Outcomes.evaluate: a position is not a position of the tests"

let check_positions tests imports =
  Array.iter
    (fun (t : test) -> List.iter (check_position tests) t.enclosing)
    tests;
  List.iter
    (fun (import : import) ->
      List.iter
        (fun (t : triple) -> check_position tests t.test)
        import.narrowing;
      List.iter
        (fun (report : report) ->
          match report.reading with
          | Unreadable -> ()
          | Bound results ->
              List.iter
                (fun (r : report_result) ->
                  List.iter (check_position tests) r.links)
                results)
        import.reports)
    imports

let class_key (t : test) =
  String.concat "\000"
    [
      Bool.to_string t.suite;
      Text.encode (Sinter_paths.Path.to_text t.path);
      Sinter_json.canonical_byte_sequence t.name;
    ]

let classes tests =
  let first =
    Array.fold_right
      (fun (i, t) map -> String_map.add (class_key t) i map)
      (Array.mapi (fun i t -> (i, t)) tests)
      String_map.empty
  in
  Array.map (fun t -> String_map.find (class_key t) first) tests

let enclosed tests =
  let sets = Array.make (Array.length tests) Int_set.empty in
  Array.iteri
    (fun u (t : test) ->
      List.iter (fun s -> sets.(s) <- Int_set.add u sets.(s)) t.enclosing)
    tests;
  sets

let numbered (import : import) =
  List.concat
    (List.mapi
       (fun f (report : report) ->
         match report.reading with
         | Unreadable -> []
         | Bound results ->
             List.mapi
               (fun i result ->
                 {
                   report_number = f + 1;
                   hash = report.hash;
                   n = i + 1;
                   result;
                 })
               results)
       import.reports)

let file_matches (r : report_result) (t : test) =
  match r.file with
  | None -> true
  | Some file -> Option.is_some (Report_path.match_length file t.path)

let linked ctx r =
  List.fold_left
    (fun set u ->
      let t = ctx.tests.(u) in
      if
        file_matches r t
        && ((not t.suite) || not (Int_set.is_empty ctx.enclosed.(u)))
      then Int_set.add u set
      else set)
    Int_set.empty r.links

let triple_order (a : triple) (b : triple) =
  match Int.compare a.report b.report with
  | 0 -> (
      match Int.compare a.result b.result with
      | 0 -> Int.compare a.test b.test
      | c -> c)
  | c -> c

let resolve index narrowing =
  List.fold_left
    (fun acc (t : triple) ->
      Option.bind acc (fun acc ->
          Option.map
            (fun position -> (position, t) :: acc)
            (Pair_map.find_opt (t.report, t.result) index)))
    (Some []) narrowing

let removed_classes ctx resolved =
  List.fold_left
    (fun map (position, (t : triple)) ->
      Int_map.update position
        (fun set ->
          Some
            (Int_set.add ctx.classes.(t.test)
               (Option.value ~default:Int_set.empty set)))
        map)
    Int_map.empty resolved

let valid ctx linked_sets resolved removed =
  List.for_all
    (fun (position, (t : triple)) -> Int_set.mem t.test linked_sets.(position))
    resolved
  && Int_map.for_all
       (fun position classes ->
         Int_set.exists
           (fun u -> not (Int_set.mem ctx.classes.(u) classes))
           linked_sets.(position))
       removed

type evaluated_import = {
  results : numbered array;
  named : Int_set.t array;
  naming : Int_set.t array;
  files : (Sinter_hashes.Hash.t * bool) list;
  triples : triple list;
}

let evaluate_import ctx (import : import) =
  let results = numbered import in
  let index =
    Pair_map.of_list
      (List.mapi (fun i (x : numbered) -> ((x.report_number, x.n), i)) results)
  in
  let narrowing = List.sort_uniq triple_order import.narrowing in
  let linked_sets =
    Array.of_list (List.map (fun x -> linked ctx x.result) results)
  in
  let resolved = resolve index narrowing in
  let removed = Option.map (removed_classes ctx) resolved in
  match (resolved, removed) with
  | Some resolved, Some removed when valid ctx linked_sets resolved removed ->
      let named =
        Array.mapi
          (fun position set ->
            match Int_map.find_opt position removed with
            | Some classes ->
                Int_set.filter
                  (fun u -> not (Int_set.mem ctx.classes.(u) classes))
                  set
            | None -> set)
          linked_sets
      in
      let naming = Array.make (Array.length ctx.tests) Int_set.empty in
      Array.iteri
        (fun index set ->
          Int_set.iter (fun u -> naming.(u) <- Int_set.add index naming.(u)) set)
        named;
      Some
        {
          results = Array.of_list results;
          named;
          naming;
          files =
            List.map
              (fun (report : report) ->
                ( report.hash,
                  match report.reading with
                  | Bound _ -> true
                  | Unreadable -> false ))
              import.reports;
          triples = narrowing;
        }
  | _ -> None

let states_pass (x : numbered) =
  match x.result.status with
  | Status.Pass -> true
  | Status.Fail | Status.Error | Status.Skip -> false

let states_fail (x : numbered) =
  match x.result.status with
  | Status.Fail | Status.Error -> true
  | Status.Pass | Status.Skip -> false

let is_skip (x : numbered) = x.result.status = Status.Skip

let some_result (e : evaluated_import) set predicate =
  Int_set.exists (fun index -> predicate e.results.(index)) set

let import_outcome ctx (e : evaluated_import) t relevant =
  let fails = some_result e relevant states_fail in
  let enclosed = ctx.enclosed.(t) in
  let passed =
    if Int_set.is_empty enclosed then some_result e e.naming.(t) states_pass
    else
      let cases = Int_set.filter (fun u -> not ctx.tests.(u).suite) enclosed in
      (not (Int_set.is_empty cases))
      && Int_set.for_all (fun u -> some_result e e.naming.(u) states_pass) cases
  in
  if passed && not fails then Passed else if fails then Failed else Not_run

let contributing (x : numbered) =
  {
    report_number = x.report_number;
    report = x.hash;
    n = x.n;
    name = x.result.name;
    status = x.result.status;
  }

let source ctx (e : evaluated_import) t =
  let group = Int_set.add t ctx.enclosed.(t) in
  let relevant =
    Int_set.fold
      (fun u acc -> Int_set.union e.naming.(u) acc)
      group Int_set.empty
  in
  let outcome = import_outcome ctx e t relevant in
  let predicate =
    match outcome with
    | Passed -> states_pass
    | Failed -> states_fail
    | Not_run -> is_skip
  in
  let group_classes = Int_set.map (fun u -> ctx.classes.(u)) group in
  {
    files = e.files;
    outcome;
    narrowing =
      List.filter
        (fun (x : triple) -> Int_set.mem ctx.classes.(x.test) group_classes)
        e.triples;
    results =
      List.filter_map
        (fun index ->
          let x = e.results.(index) in
          if predicate x then Some (contributing x) else None)
        (Int_set.elements relevant);
  }

let ambiguous_in ctx (e : evaluated_import) t =
  Int_set.exists
    (fun index ->
      Int_set.exists
        (fun u -> ctx.classes.(u) <> ctx.classes.(t))
        e.named.(index))
    e.naming.(t)

let tree_outcome (sources : source list) =
  if List.exists (fun (s : source) -> s.outcome = Passed) sources then Passed
  else if List.exists (fun (s : source) -> s.outcome = Failed) sources then
    Failed
  else Not_run

let per_test ctx evaluated t =
  let sources = List.map (fun e -> source ctx e t) evaluated in
  {
    outcome = tree_outcome sources;
    ambiguous = List.exists (fun e -> ambiguous_in ctx e t) evaluated;
    sources;
  }

(* @satisfies junit#give-test-outcomes@r1
   @satisfies junit#isolate-tree-evidence@r1
   The function evaluates only the imports that it receives for one tree. It
   checks the narrowing of each import, removes the narrowed result links, and
   gives each test its outcome, its ambiguous-result status, and one outcome
   source for each import. *)
let evaluate tests imports =
  check_positions tests imports;
  let ctx = { tests; classes = classes tests; enclosed = enclosed tests } in
  let evaluated =
    List.fold_left
      (fun acc (position, import) ->
        Result.bind acc (fun acc ->
            match evaluate_import ctx import with
            | Some e -> Ok (e :: acc)
            | None -> Error (Invalid_narrowing { import = position })))
      (Ok [])
      (List.mapi (fun i import -> (i + 1, import)) imports)
  in
  Result.map
    (fun reversed ->
      let evaluated = List.rev reversed in
      {
        imports = List.length imports;
        tests = Array.init (Array.length tests) (per_test ctx evaluated);
      })
    evaluated

let has_evidence (e : evaluation) = e.imports > 0

let get (e : evaluation) i : per_test =
  if i < 0 || i >= Array.length e.tests then
    invalid_arg "Outcomes: the position is not a position of the tests"
  else e.tests.(i)

let outcome e i = (get e i).outcome
let ambiguous e i = (get e i).ambiguous
let sources e i = (get e i).sources
