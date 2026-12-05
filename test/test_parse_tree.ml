(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_grammars
module Gen = QCheck2.Gen

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Test_parse_tree.text"

let text_of_uchars chars =
  let buffer = Buffer.create 16 in
  List.iter (Buffer.add_utf_8_uchar buffer) chars;
  text (Buffer.contents buffer)

let word n = String.init 4 (fun k -> Char.chr ((n lsr (8 * k)) land 0xff))

type node = { depth : int; symbol : int; start : int; end_ : int }

let record ?(flags = 0) ?count nodes =
  let count = Option.value count ~default:(List.length nodes) in
  word count ^ word flags
  ^ String.concat ""
      (List.map
         (fun n -> word n.depth ^ word n.symbol ^ word n.start ^ word n.end_)
         nodes)

let node depth symbol start end_ = { depth; symbol; start; end_ }

let node_types =
  Array.append
    (Array.map
       (fun s -> Some (text s))
       [| "end"; "{"; "}"; "object"; "document"; "ERROR" |])
    [| None |]

let error_text = function
  | Parse_tree.Wrong_length -> "wrong length"
  | Wrong_flags k -> Printf.sprintf "wrong flags %d" k
  | Wrong_depth k -> Printf.sprintf "wrong depth %d" k
  | Unknown_symbol k -> Printf.sprintf "unknown symbol %d" k

let decode ?(node_types = node_types) subject r =
  Parse_tree.decode ~node_types (Text.Indexed.of_text subject) r

let decoded ?node_types subject r =
  match decode ?node_types (text subject) r with
  | Ok t -> t
  | Error e -> Alcotest.failf "no tree: %s" (error_text e)

let fails what expected ?node_types subject r =
  match decode ?node_types (text subject) r with
  | Ok _ -> Alcotest.failf "%s: a tree" what
  | Error e -> Alcotest.(check string) what (error_text expected) (error_text e)

let case name f = Alcotest.test_case name `Quick f

let nth tree k =
  match Parse_tree.node tree k with
  | Some n -> n
  | None -> Alcotest.failf "no node %d" k

let index (n : Parse_tree.node) = (n :> int)
let indexes nodes = List.map index nodes

let slice_text = function
  | Some (s : Text.slice) -> Printf.sprintf "%d-%d" s.from s.to_
  | None -> "none"

let type_text = function Some t -> Text.encode t | None -> "<none>"

let tree_of_braces_in_json =
  [ node 0 4 0 3; node 1 3 0 2; node 2 1 0 1; node 2 2 1 2 ]

let parse_text_cases =
  [
    case "the parse text adds a line feed when the text does not end with one"
      (fun () ->
        List.iter
          (fun (t, expected) ->
            Alcotest.(check string)
              (Printf.sprintf "%S" t) expected
              (Parse_tree.parse_text (text t)))
          [
            ("", "\n");
            ("\n", "\n");
            ("a", "a\n");
            ("a\n", "a\n");
            ("a\r", "a\r\n");
            ("a\r\n", "a\r\n");
            ("\n\n", "\n\n");
            ("\xef\xbb\xbf", "\xef\xbb\xbf\n");
            ("\xc3\xa9", "\xc3\xa9\n");
            ("a\xe2\x80\xa8", "a\xe2\x80\xa8\n");
          ]);
  ]

let decode_cases =
  [
    case "a record gives its nodes in the order of the parse tree" (fun () ->
        let t = decoded "{}" (record tree_of_braces_in_json) in
        Alcotest.(check int) "node_count" 4 (Parse_tree.node_count t);
        Alcotest.(check int) "root" 0 (index (Parse_tree.root t));
        Alcotest.(check (list int))
          "children of the root" [ 1 ]
          (indexes (Parse_tree.children t (Parse_tree.root t)));
        Alcotest.(check (list int))
          "children of the object" [ 2; 3 ]
          (indexes (Parse_tree.children t (nth t 1)));
        Alcotest.(check (list int))
          "children of a leaf" []
          (indexes (Parse_tree.children t (nth t 3)));
        Alcotest.(check (list string))
          "node types"
          [ "document"; "object"; "{"; "}" ]
          (List.init 4 (fun k -> type_text (Parse_tree.node_type t (nth t k))));
        Alcotest.(check (list int))
          "start bytes" [ 0; 0; 0; 1 ]
          (List.init 4 (fun k -> Parse_tree.start_byte t (nth t k)));
        Alcotest.(check (list int))
          "end bytes" [ 3; 2; 1; 2 ]
          (List.init 4 (fun k -> Parse_tree.end_byte t (nth t k)));
        Alcotest.(check string)
          "the text" "{}"
          (Text.encode (Parse_tree.text t));
        Alcotest.(check string)
          "the indexed text" "{}"
          (Text.encode (Text.Indexed.text (Parse_tree.indexed t)));
        Alcotest.(check bool) "no error" false (Parse_tree.root_has_error t));
    case "the flag 1 says that the root has an error" (fun () ->
        let t = decoded "{}" (record ~flags:1 tree_of_braces_in_json) in
        Alcotest.(check bool)
          "root_has_error" true
          (Parse_tree.root_has_error t));
    case "a symbol whose name is not valid UTF-8 has no node type" (fun () ->
        let t = decoded "{}" (record [ node 0 4 0 3; node 1 6 0 2 ]) in
        Alcotest.(check string)
          "the node type" "<none>"
          (type_text (Parse_tree.node_type t (nth t 1))));
    case "node gives None outside the nodes" (fun () ->
        let t = decoded "{}" (record tree_of_braces_in_json) in
        List.iter
          (fun k ->
            if Parse_tree.node t k <> None then Alcotest.failf "a node %d" k)
          [ -1; 4; max_int; min_int ]);
    case "a record of a wrong length gives Wrong_length" (fun () ->
        let one = [ node 0 4 0 3 ] in
        List.iter
          (fun (what, r) -> fails what Wrong_length "{}" r)
          [
            ("no byte", "");
            ("seven bytes", String.make 7 '\x00');
            ("no node", record []);
            ("a count of 1 and no node", record ~count:1 []);
            ("a count of 2 and one node", record ~count:2 one);
            ("a count of 1 and two nodes", record ~count:1 (one @ one));
            ("a byte more", record one ^ "\x00");
            ("a byte less", String.sub (record one) 0 23);
            ("a huge count", record ~count:0xffff_ffff one);
          ]);
    case "flags other than 0 and 1 give Wrong_flags" (fun () ->
        fails "2" (Wrong_flags 2) "{}" (record ~flags:2 tree_of_braces_in_json);
        fails "2^32 - 1" (Wrong_flags 0xffff_ffff) "{}"
          (record ~flags:0xffff_ffff tree_of_braces_in_json));
    case
      "a depth that the order of the parse tree does not allow gives \
       Wrong_depth" (fun () ->
        fails "a root of depth 1" (Wrong_depth 0) "{}" (record [ node 1 4 0 3 ]);
        fails "a second root" (Wrong_depth 1) "{}"
          (record [ node 0 4 0 3; node 0 3 0 2 ]);
        fails "a child of a child that does not exist" (Wrong_depth 1) "{}"
          (record [ node 0 4 0 3; node 2 3 0 2 ]);
        fails "a jump of two levels" (Wrong_depth 3) "{}"
          (record [ node 0 4 0 3; node 1 3 0 2; node 2 1 0 1; node 4 2 1 2 ]));
    case "a symbol with no entry in node_types gives Unknown_symbol" (fun () ->
        fails "the length of node_types" (Unknown_symbol 2) "{}"
          (record [ node 0 4 0 3; node 1 3 0 2; node 2 7 0 1 ]);
        fails "65534" (Unknown_symbol 0) "{}" (record [ node 0 65534 0 3 ]));
    case "a zero-width node at the end of the parse text is allowed" (fun () ->
        let t = decoded "{}" (record [ node 0 4 0 3; node 1 3 3 3 ]) in
        Alcotest.(check int) "start" 3 (Parse_tree.start_byte t (nth t 1));
        Alcotest.(check string)
          "slice" "2-2"
          (slice_text (Parse_tree.slice t (nth t 1))));
  ]

(* @verifies packs#parse-files@r1
   Each case checks the valid slice of a node in a text: the bytes of the node
   must be boundaries of the parse text with the start at or before the end,
   and the slice is clamped to the body of the text and to its last boundary,
   so the byte order mark and the added line feed are never inside a slice. *)
let slice_cases =
  let slice_of subject nodes k =
    let t = decoded subject (record nodes) in
    slice_text (Parse_tree.slice t (nth t k))
  in
  [
    case "the slice of a node leaves out the line feed of the parse text"
      (fun () ->
        Alcotest.(check string)
          "the root of {}" "0-2"
          (slice_of "{}" tree_of_braces_in_json 0);
        Alcotest.(check string)
          "the object" "0-2"
          (slice_of "{}" tree_of_braces_in_json 1);
        Alcotest.(check string)
          "a node on the added line feed" "2-2"
          (slice_of "{}" [ node 0 4 0 3; node 1 3 2 3 ] 1);
        Alcotest.(check string)
          "a text that ends with a line feed" "0-3"
          (slice_of "{}\n" [ node 0 4 0 3 ] 0);
        Alcotest.(check string)
          "past the end of a text that ends with a line feed" "none"
          (slice_of "{}\n" [ node 0 4 0 4 ] 0));
    case "the slice of a node leaves out the byte order mark" (fun () ->
        let subject = "\xef\xbb\xbfab" in
        let nodes =
          [ node 0 4 0 6; node 1 3 0 3; node 1 3 3 4; node 1 3 5 6 ]
        in
        Alcotest.(check string) "the root" "1-3" (slice_of subject nodes 0);
        Alcotest.(check string) "the mark" "1-1" (slice_of subject nodes 1);
        Alcotest.(check string) "a" "1-2" (slice_of subject nodes 2);
        Alcotest.(check string) "the line feed" "3-3" (slice_of subject nodes 3));
    case "the slice of a node counts characters, not bytes" (fun () ->
        let subject = "\xc3\xa9\xf0\x9f\x98\x80" in
        let nodes = [ node 0 4 0 7; node 1 3 0 2; node 1 3 2 6 ] in
        Alcotest.(check string) "the root" "0-2" (slice_of subject nodes 0);
        Alcotest.(check string) "the e" "0-1" (slice_of subject nodes 1);
        Alcotest.(check string) "the emoji" "1-2" (slice_of subject nodes 2));
    case "a node whose bytes are not boundaries has no slice" (fun () ->
        let subject = "\xc3\xa9" in
        Alcotest.(check string)
          "a start inside a character" "none"
          (slice_of subject [ node 0 4 0 3; node 1 3 1 2 ] 1);
        Alcotest.(check string)
          "an end inside a character" "none"
          (slice_of subject [ node 0 4 0 3; node 1 3 0 1 ] 1);
        Alcotest.(check string)
          "an end past the parse text" "none"
          (slice_of "{}" [ node 0 4 0 4 ] 0);
        Alcotest.(check string)
          "a start past the parse text" "none"
          (slice_of "{}" [ node 0 4 4 4 ] 0);
        Alcotest.(check string)
          "an end of 2^32 - 1" "none"
          (slice_of "{}" [ node 0 4 0 0xffff_ffff ] 0);
        Alcotest.(check string)
          "a start after the end" "none"
          (slice_of "{}" [ node 0 4 0 3; node 1 3 2 1 ] 1));
    case "a node without a slice keeps its bytes and its tree" (fun () ->
        let t = decoded "\xc3\xa9" (record [ node 0 4 0 3; node 1 3 1 2 ]) in
        Alcotest.(check (list int))
          "bytes" [ 1; 2 ]
          [ Parse_tree.start_byte t (nth t 1); Parse_tree.end_byte t (nth t 1) ];
        Alcotest.(check (list int))
          "children" [ 1 ]
          (indexes (Parse_tree.children t (Parse_tree.root t))));
  ]

(* @verifies packs#parse-files@r1
   A node encloses a distinct node when its slice starts at or before and ends
   at or after the slice of the other node, and the other node does not come
   before it in parse-tree order; so of two nodes with one slice, only the
   earlier one encloses the later one, and no node encloses itself. *)
let encloses_cases =
  [
    case "a node encloses its descendants and nodes of the same slice after it"
      (fun () ->
        let t =
          decoded "abcd"
            (record
               [
                 node 0 4 0 5;
                 node 1 3 0 2;
                 node 2 1 0 2;
                 node 1 3 2 4;
                 node 1 3 4 4;
               ])
        in
        let e a b = Parse_tree.encloses t (nth t a) (nth t b) in
        Alcotest.(check bool) "root encloses a child" true (e 0 1);
        Alcotest.(check bool) "root encloses a grandchild" true (e 0 2);
        Alcotest.(check bool) "a child does not enclose the root" false (e 1 0);
        Alcotest.(check bool)
          "a node encloses a later node of the same slice" true (e 1 2);
        Alcotest.(check bool)
          "a node does not enclose an earlier node of the same slice" false
          (e 2 1);
        Alcotest.(check bool) "no node encloses itself" false (e 1 1);
        Alcotest.(check bool) "siblings do not enclose" false (e 1 3);
        Alcotest.(check bool)
          "an empty node at the end of a sibling" true (e 3 4);
        Alcotest.(check bool) "an empty node" false (e 4 3));
    case "a node without a valid slice neither encloses nor is enclosed"
      (fun () ->
        let t =
          decoded "\xc3\xa9"
            (record [ node 0 4 0 3; node 1 3 1 2; node 1 3 0 2 ])
        in
        let e a b = Parse_tree.encloses t (nth t a) (nth t b) in
        Alcotest.(check bool) "valid to invalid" false (e 0 1);
        Alcotest.(check bool) "invalid to valid" false (e 1 2);
        Alcotest.(check bool) "invalid to invalid" false (e 1 1));
    case "File_parse.encloses follows the same three conditions" (fun () ->
        let s from to_ = { Text.from; to_ } in
        let e a sa b sb =
          File_parse.encloses ~node_order:a ~slice:sa ~other_order:b
            ~other_slice:sb
        in
        Alcotest.(check bool) "wider and earlier" true (e 0 (s 0 5) 1 (s 1 3));
        Alcotest.(check bool) "wider and later" false (e 2 (s 0 5) 1 (s 1 3));
        Alcotest.(check bool) "same slice, earlier" true (e 0 (s 1 3) 1 (s 1 3));
        Alcotest.(check bool) "same slice, later" false (e 1 (s 1 3) 0 (s 1 3));
        Alcotest.(check bool) "itself" false (e 1 (s 1 3) 1 (s 1 3));
        Alcotest.(check bool) "overlap" false (e 0 (s 0 3) 1 (s 2 4));
        Alcotest.(check bool) "empty inside" true (e 0 (s 0 3) 4 (s 3 3)));
  ]

let parse_chars chars =
  match List.rev chars with
  | u :: _ when Uchar.to_int u = 0x0a -> chars
  | _ -> chars @ [ Uchar.of_int 0x0a ]

let byte_offsets_of_parse_text_boundaries chars =
  let offsets =
    List.fold_left
      (fun acc u -> (List.hd acc + Uchar.utf_8_byte_length u) :: acc)
      [ 0 ] (parse_chars chars)
  in
  Array.of_list (List.rev offsets)

let gen_chars =
  let piece =
    Gen.oneof
      [
        Gen.oneof_list
          (List.map Uchar.of_int [ 0x61; 0x0a; 0x0d; 0xe9; 0x1f600 ]);
        Gen.map Uchar.of_int (Gen.int_range 0x20 0x7e);
      ]
  in
  Gen.(
    pair bool (list_size (int_range 0 8) piece) >|= fun (bom, cs) ->
    if bom then Uchar.of_int 0xfeff :: cs else cs)

let gen_tree =
  Gen.(
    gen_chars >>= fun chars ->
    let bounds = byte_offsets_of_parse_text_boundaries chars in
    let nb = Array.length bounds in
    let last = bounds.(nb - 1) in
    int_range 1 10 >>= fun count ->
    let rec nodes k prev acc =
      if k = count then return (List.rev acc)
      else
        (if k = 0 then oneof_weighted [ (12, return 0); (1, return 1) ]
         else
           oneof_weighted
             [ (12, int_range 1 (prev + 1)); (1, int_range 0 (prev + 2)) ])
        >>= fun depth ->
        oneof_weighted
          [
            (12, int_range 0 (Array.length node_types - 1));
            (1, return (Array.length node_types));
          ]
        >>= fun symbol ->
        oneof_weighted
          [
            ( 8,
              int_range 0 (nb - 1) >>= fun a ->
              int_range a (nb - 1) >|= fun b -> (bounds.(a), bounds.(b)) );
            ( 2,
              int_range 0 (last + 1) >>= fun a ->
              int_range 0 (last + 1) >|= fun b -> (a, b) );
          ]
        >>= fun (s, e) ->
        nodes (k + 1) (max 0 depth) (node depth symbol s e :: acc)
    in
    pair bool (nodes 0 0 []) >|= fun (flag, ns) -> (chars, flag, ns))

let boundary_of bounds byte =
  let n = Array.length bounds in
  let rec go k =
    if k = n then None else if bounds.(k) = byte then Some k else go (k + 1)
  in
  go 0

let reference_errors ns =
  let arr = Array.of_list ns in
  let n_types = Array.length node_types in
  List.concat
    (List.mapi
       (fun k cur ->
         let valid_depth =
           if k = 0 then cur.depth = 0
           else cur.depth >= 1 && cur.depth <= arr.(k - 1).depth + 1
         in
         (if valid_depth then [] else [ Parse_tree.Wrong_depth k ])
         @
         if cur.symbol < 0 || cur.symbol >= n_types then [ Unknown_symbol k ]
         else [])
       ns)

let reference_slice chars n =
  let bounds = byte_offsets_of_parse_text_boundaries chars in
  let b =
    if chars <> [] && Uchar.to_int (List.hd chars) = 0xfeff then 1 else 0
  in
  let l = List.length chars in
  match (boundary_of bounds n.start, boundary_of bounds n.end_) with
  | Some s, Some e when n.start <= n.end_ ->
      Some { Text.from = max b (min s l); to_ = max b (min e l) }
  | _ -> None

let parent_of nodes k =
  let arr = Array.of_list nodes in
  let d = arr.(k).depth in
  let rec back j = if arr.(j).depth = d - 1 then j else back (j - 1) in
  back (k - 1)

let print_tree (chars, flag, ns) =
  Printf.sprintf "%S %b [%s]"
    (Text.encode (text_of_uchars chars))
    flag
    (String.concat "; "
       (List.map
          (fun n ->
            Printf.sprintf "%d %d %d %d" n.depth n.symbol n.start n.end_)
          ns))

let reference_encloses (a, sa) (b, sb) =
  match (sa, sb) with
  | Some (sa : Text.slice), Some (sb : Text.slice) ->
      a <> b && sa.from <= sb.from && sa.to_ >= sb.to_ && not (b < a)
  | _ -> false

let property_cases =
  [
    (* @verifies packs#parse-files@r1
       For generated records with valid and invalid depths, symbols, and byte
       offsets, Parse_tree.decode refuses a record only for a broken depth or
       symbol, and an accepted tree gives back each node, its children in
       parse-tree order, its node type, its bytes, the valid slice of the term
       parse-tree, and the enclosure of the term enclosed-node. *)
    QCheck_alcotest.to_alcotest ~speed_level:`Quick
      (QCheck2.Test.make ~count:2000
         ~name:
           "a record gives back each node, its children, its slice, and its \
            enclosures" ~print:print_tree gen_tree (fun (chars, flag, ns) ->
           let subject = text_of_uchars chars in
           let r = record ~flags:(if flag then 1 else 0) ns in
           match (decode subject r, reference_errors ns) with
           | Error e, [] ->
               QCheck2.Test.fail_reportf "no tree: %s" (error_text e)
           | Error e, expected ->
               List.mem e expected
               || QCheck2.Test.fail_reportf "unexpected %s" (error_text e)
           | Ok _, _ :: _ -> QCheck2.Test.fail_reportf "a tree"
           | Ok t, [] ->
               let count = List.length ns in
               let slices =
                 List.mapi (fun k n -> (k, reference_slice chars n)) ns
               in
               Parse_tree.node_count t = count
               && Parse_tree.root_has_error t = flag
               && List.for_all
                    (fun k ->
                      let n = List.nth ns k and tn = nth t k in
                      let expected_children =
                        List.filter
                          (fun j -> j > 0 && parent_of ns j = k)
                          (List.init count Fun.id)
                      in
                      Option.equal Text.equal
                        (Parse_tree.node_type t tn)
                        node_types.(n.symbol)
                      && Parse_tree.start_byte t tn = n.start
                      && Parse_tree.end_byte t tn = n.end_
                      && indexes (Parse_tree.children t tn) = expected_children
                      && Parse_tree.slice t tn = snd (List.nth slices k))
                    (List.init count Fun.id)
               && List.for_all
                    (fun (a, sa) ->
                      List.for_all
                        (fun (b, sb) ->
                          Parse_tree.encloses t (nth t a) (nth t b)
                          = reference_encloses (a, sa) (b, sb))
                        slices)
                    slices));
    QCheck_alcotest.to_alcotest ~speed_level:`Quick
      (QCheck2.Test.make ~count:1000 ~name:"decode never raises on any record"
         ~print:(fun (r, s) -> Printf.sprintf "%S on %S" r s)
         Gen.(
           pair
             (oneof
                [
                  string_size (int_range 0 80);
                  map
                    (fun ws -> String.concat "" (List.map word ws))
                    (list_size (int_range 0 20)
                       (oneof [ int_range 0 8; int_range 0 0xffff_ffff ]));
                ])
             (oneof_list [ ""; "{}"; "\xc3\xa9"; "\xef\xbb\xbfa\n" ]))
         (fun (r, s) -> match decode (text s) r with Ok _ | Error _ -> true));
  ]

let growth_cases =
  [
    case "the work of decode grows linearly" (fun () ->
        Counted_work.check_growth ~margin:2.0 ~sizes:(1_000, 8_000)
          ~input:(fun n ->
            let subject =
              Text.Indexed.of_text
                (text (String.concat "" (List.init n (fun _ -> "\xc3\xa9"))))
            in
            let nodes =
              node 0 4 0 ((2 * n) + 1)
              :: List.init (n - 1) (fun k -> node 1 3 (2 * k) ((2 * k) + 2))
            in
            (subject, record nodes))
          (fun (subject, r) -> Parse_tree.decode ~node_types subject r));
    case "the work of decode grows linearly on a deep chain" (fun () ->
        Counted_work.check_growth ~margin:2.0 ~sizes:(1_000, 8_000)
          ~input:(fun n ->
            let subject = Text.Indexed.of_text (text (String.make n 'a')) in
            let nodes = List.init n (fun k -> node k 3 0 (n - k)) in
            (subject, record nodes))
          (fun (subject, r) -> Parse_tree.decode ~node_types subject r));
    case "the work of parse_text grows linearly" (fun () ->
        Counted_work.check_growth ~margin:2.0 ~sizes:(1_000, 8_000)
          ~input:(fun n -> text (String.make n 'a'))
          Parse_tree.parse_text);
  ]

let tests =
  parse_text_cases @ decode_cases @ slice_cases @ encloses_cases
  @ property_cases @ growth_cases
