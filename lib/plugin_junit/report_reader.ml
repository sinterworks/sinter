(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module String_map = Map.Make (String)

type recognition = Recognized | Not_recognized

type entries = {
  data : Runner_data.t;
  tests : (Test_entry.t * Name_pattern.t) list;
}

type reading =
  | Unreadable
  | Bound of { results : Test_result.t list; links : (int * Text.t) list }

let applies (root : Sinter_xml.element) = function
  | Runner_data.Root_name name -> String.equal root.name name
  | Runner_data.Root_attribute { element; attribute; value } ->
      String.equal root.name element
      && Option.equal String.equal
           (Sinter_xml.attribute attribute root)
           (Some value)

(* @satisfies junit#recognize-junit-reports@r1
   @satisfies junit#read-only-report-content@r1
   @satisfies junit#end-report-readings@r1
   The function reads the report bytes without opening any other resource. It
   recognizes the report when the root element is a test suite element or a
   test suites element, and when recognize is empty or one of its members fits
   the root element. *)
let recognize (data : Runner_data.t) bytes =
  match Report_xml.read bytes with
  | Some report
    when List.is_empty data.recognize
         || List.exists (applies report.root) data.recognize ->
      Recognized
  | Some _ | None -> Not_recognized

let entries data tests =
  let ids =
    List.fold_left
      (fun ids (test : Test_entry.t) ->
        let id = Text.encode test.id in
        if String_map.mem id ids then
          invalid_arg "Report_reader.entries: two entries have equal ids"
        else String_map.add id test ids)
      String_map.empty tests
  in
  List.fold_left
    (fun acc (_, test) ->
      Result.bind acc (fun acc ->
          Result.map
            (fun pattern -> (test, pattern) :: acc)
            (Name_pattern.make data test)))
    (Ok []) (String_map.bindings ids)
  |> Result.map (fun tests -> { data; tests = List.rev tests })

let has_child name (e : Sinter_xml.element) =
  List.exists
    (fun (child : Sinter_xml.element) -> String.equal child.name name)
    (Sinter_xml.child_elements e)

let status (data : Runner_data.t) (e : Sinter_xml.element) =
  if has_child "error" e then Status.Error
  else if has_child "failure" e then Status.Fail
  else if
    has_child "skipped" e
    || List.exists
         (fun (attribute, value) ->
           Option.equal String.equal
             (Sinter_xml.attribute attribute e)
             (Some value))
         data.not_run
  then Status.Skip
  else Status.Pass

let name_parts (data : Runner_data.t) (case : Report_xml.case) =
  let values =
    List.concat_map
      (function
        | Runner_data.Suites ->
            List.map (Sinter_xml.attribute "name") case.outer
        | Runner_data.Case_attribute a ->
            [ Sinter_xml.attribute a case.element ])
      data.path
  in
  if List.for_all Option.is_some values then
    List.map Code_points.text (List.filter_map Fun.id values)
  else []

let first_with a elements = List.find_map (Sinter_xml.attribute a) elements

let file_value (report : Report_xml.t) (case : Report_xml.case) = function
  | Runner_data.Case_file a -> Sinter_xml.attribute a case.element
  | Runner_data.Suite_file a -> first_with a (List.rev case.outer)
  | Runner_data.Document_file a -> first_with a report.suites

let file (data : Runner_data.t) report case =
  List.find_map
    (fun member ->
      Option.bind (file_value report case member) (fun value ->
          let text = Code_points.text value in
          if List.is_empty (Report_path.parts text) then None else Some text))
    data.file

let is_digits s =
  String.length s > 0 && String.for_all (fun c -> c >= '0' && c <= '9') s

let bounded value =
  if value > Sinter_json.max_integer then Error Limit.Number_size else Ok value

let whole s =
  String.fold_left
    (fun acc c ->
      Result.bind acc (fun value ->
          bounded ((value * 10) + Char.code c - Char.code '0')))
    (Ok 0) s

let line (data : Runner_data.t) (e : Sinter_xml.element) =
  match Option.bind data.line (fun a -> Sinter_xml.attribute a e) with
  | Some value when is_digits value ->
      Result.bind (whole value) (fun k ->
          let line = k + 1 - data.line_base in
          if line >= 1 then Result.map Option.some (bounded line) else Ok None)
  | Some _ | None -> Ok None

let milliseconds fraction =
  int_of_string
    (String.init 3 (fun i ->
         if i < String.length fraction then fraction.[i] else '0'))

let duration (e : Sinter_xml.element) =
  match Sinter_xml.attribute "time" e with
  | None -> Ok None
  | Some value -> (
      let seconds, fraction =
        match String.index_opt value '.' with
        | Some i ->
            ( String.sub value 0 i,
              Some (String.sub value (i + 1) (String.length value - i - 1)) )
        | None -> (value, None)
      in
      match fraction with
      | Some f when not (is_digits f) -> Ok None
      | _ when not (is_digits seconds) -> Ok None
      | _ ->
          Result.bind (whole seconds) (fun s ->
              if s > Sinter_json.max_integer / 1000 then Error Limit.Number_size
              else
                Result.map Option.some
                  (bounded
                     ((s * 1000)
                     + milliseconds (Option.value ~default:"" fraction)))))

let result data report (case : Report_xml.case) =
  let parts = name_parts data case in
  Result.bind (line data case.element) (fun line ->
      Result.map
        (fun duration ->
          {
            Test_result.parts;
            name =
              Code_points.text (String.concat " " (List.map Text.encode parts));
            status = status data case.element;
            file = file data report case;
            line;
            duration;
          })
        (duration case.element))

let candidates (entries : entries) = function
  | None -> entries.tests
  | Some file ->
      let count = List.length (Report_path.parts file) in
      let kept =
        List.filter_map
          (fun ((test : Test_entry.t), pattern) ->
            Option.map
              (fun k -> (k, (test, pattern)))
              (Report_path.match_length file test.path))
          entries.tests
      in
      let whole = List.filter (fun (k, _) -> k = count) kept in
      List.map snd (if List.is_empty whole then kept else whole)

let links entries n (result : Test_result.t) =
  if List.is_empty result.parts then []
  else
    List.filter_map
      (fun ((test : Test_entry.t), pattern) ->
        if Name_pattern.matches pattern result.parts then Some (n, test.id)
        else None)
      (candidates entries result.file)

(* @satisfies junit#read-report-file@r1
   @satisfies junit#read-only-report-content@r1
   @satisfies junit#end-report-readings@r1
   The function reads each test case of a recognized report into a test result
   with its name parts, status, file, line, and duration, and it links each
   result to the test entries whose patterns its name parts match. It ends
   every reading, and it gives a limit when a number or a pattern test reaches
   one. *)
let read entries bytes =
  match Report_xml.read bytes with
  | None -> Ok Unreadable
  | Some report ->
      List.fold_left
        (fun acc case ->
          Result.bind acc (fun acc ->
              Result.map (fun r -> r :: acc) (result entries.data report case)))
        (Ok []) report.cases
      |> Result.map (fun reversed ->
          let results = List.rev reversed in
          Bound
            {
              results;
              links =
                List.concat
                  (List.mapi (fun i r -> links entries (i + 1) r) results);
            })
