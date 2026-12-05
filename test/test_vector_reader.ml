(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let schema = Alcotest.(option string)

let read_reads_no_file () =
  let set = Vectors.read "no-such-design" in
  let raises_sys_error () =
    match Vectors.vectors set "any" with
    | exception Sys_error _ -> true
    | _ -> false
  in
  Alcotest.(check bool)
    "the first call raises Sys_error" true (raises_sys_error ());
  Alcotest.(check bool)
    "the second call raises Sys_error" true (raises_sys_error ());
  let groups =
    [ Vectors.group set ~name:"any" ~form:"#any@r1" (fun _ -> `Null) ]
  in
  let cases =
    Vectors.covers "no-such-design" set groups
    :: Vectors.tests "no-such-design" groups
  in
  List.iter
    (fun (name, _, run) ->
      Alcotest.(check bool)
        (name ^ " raises Sys_error when it runs")
        true
        (match run () with exception Sys_error _ -> true | () -> false))
    cases

let set_vectors_read_reads_no_file () =
  let set = Set_vectors.read "no-such-design" in
  let raises_sys_error name f =
    List.iter
      (fun call ->
        Alcotest.(check bool)
          (Printf.sprintf "the %s call of %s raises Sys_error" call name)
          true
          (match f () with exception Sys_error _ -> true | _ -> false))
      [ "first"; "second" ]
  in
  raises_sys_error "set" (fun () -> ignore (Set_vectors.set set));
  raises_sys_error "vectors" (fun () -> ignore (Set_vectors.vectors set "any"));
  let groups =
    [
      Set_vectors.group set ~name:"any" ~form:"#any@r1" (fun _ ->
          { Set_vectors.result = None; values = Set_vectors.object_ [] });
    ]
  in
  List.iter
    (fun (name, _, run) -> raises_sys_error name run)
    (Set_vectors.covers "no-such-design" set groups
    :: Set_vectors.tests "no-such-design" groups)

let read_gives_the_vectors_of_a_group_in_line_order () =
  let lines =
    List.map
      (fun (vector : Vectors.vector) -> vector.line)
      (Vectors.vectors (Vectors.read "data-forms.hashes") "compute")
  in
  Alcotest.(check bool) "the group holds vectors" true (lines <> []);
  Alcotest.(check (list int))
    "the lines are in order"
    (List.sort Int.compare lines)
    lines

let a_pin_gives_its_part_name () =
  List.iter
    (fun (form, part) ->
      Alcotest.check schema form (Some part) (Vectors.form_pin_schema form))
    [
      ("#compute-hash-vector@r1", "compute-hash-vector");
      ("#compute-hash-vector@r1.2-rc+1", "compute-hash-vector");
      ("#item-vector@2026-01", "item-vector");
      ("#read_json.vector@draft-2", "read_json.vector");
      ("#a@!$%&'()+-.:;<>?^_`|~", "a");
      ("#A0@r1", "A0");
    ]

let a_text_that_is_no_pin_gives_none () =
  List.iter
    (fun form -> Alcotest.check schema form None (Vectors.form_pin_schema form))
    [
      "";
      "#";
      "#compute-hash-vector=v1";
      "compute-hash-vector@r1";
      "#@r1";
      "#a@";
      "#-a@r1";
      "#a-@r1";
      "#a--b@r1";
      "#_a@r1";
      "#a.@r1";
      "#a_.b@r1";
      "#a..b@r1";
      "#a b@r1";
      "#a@r1@r2";
      "#a@r\"1";
      "#a@r\\1";
      "#a@r 1";
    ]

let in_label code =
  code = 0x21
  || (code >= 0x24 && code <= 0x29)
  || code = 0x2B
  || (code >= 0x2D && code <= 0x2E)
  || (code >= 0x30 && code <= 0x3C)
  || (code >= 0x3E && code <= 0x3F)
  || (code >= 0x41 && code <= 0x5A)
  || (code >= 0x5E && code <= 0x7A)
  || code = 0x7C || code = 0x7E

let a_label_byte_is_valid_when_the_label_production_holds_it () =
  for code = 0 to 255 do
    let form = "#a@" ^ String.make 1 (Char.chr code) in
    Alcotest.check schema
      (Printf.sprintf "the label byte 0x%02X" code)
      (if in_label code then Some "a" else None)
      (Vectors.form_pin_schema form)
  done

let tests =
  [
    Alcotest.test_case "read reads no file until a call needs the lines" `Quick
      read_reads_no_file;
    Alcotest.test_case "Set_vectors.read reads no file until a call needs it"
      `Quick set_vectors_read_reads_no_file;
    Alcotest.test_case "vectors gives the vectors of a group in line order"
      `Quick read_gives_the_vectors_of_a_group_in_line_order;
    Alcotest.test_case "a form pin gives its part name" `Quick
      a_pin_gives_its_part_name;
    Alcotest.test_case "a text that is not a form pin gives none" `Quick
      a_text_that_is_no_pin_gives_none;
    Alcotest.test_case
      "a label byte is valid when the production label holds it" `Quick
      a_label_byte_is_valid_when_the_label_production_holds_it;
  ]
