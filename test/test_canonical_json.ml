(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Json = Sinter_json
module Decode = Sinter_json.Decode
module Hex_bytes = Sinter_json.Hex_bytes
module Gen = QCheck2.Gen
module V = Vector_json
module S = Set_vectors

let property ?(count = 300) ~name ~print generator check =
  QCheck_alcotest.to_alcotest ~speed_level:`Quick
    (QCheck2.Test.make ~count ~name ~print generator check)

let text_of bytes =
  match Text.decode bytes with
  | Ok text -> text
  | Error _ -> invalid_arg "text_of"

let rec all_some = function
  | [] -> Some []
  | None :: _ -> None
  | Some x :: rest -> Option.map (fun rest -> x :: rest) (all_some rest)

let model_text = function
  | V.Text bytes -> Result.to_option (Text.decode bytes)
  | V.No_text _ -> None

let rec of_model : V.t -> Json.t option = function
  | V.Null -> None
  | V.Bool value -> Some (Json.boolean value)
  | V.Number number -> Option.bind (V.integer number) Json.integer
  | V.String string -> Option.map Json.string (model_text string)
  | V.Array elements ->
      Option.map Json.array (all_some (List.map of_model elements))
  | V.Object members ->
      Option.bind
        (all_some
           (List.map
              (fun (key, value) ->
                match (model_text key, of_model value) with
                | Some key, Some value -> Some (key, value)
                | _ -> None)
              members))
        Json.object_

let json_value thing =
  match of_model thing with
  | Some value -> value
  | None -> Alcotest.failf "not a JSON value: %s" (V.print thing)

let rec basic_of_json : Json.t -> Yojson.Basic.t = function
  | Json.String text -> `String (Text.encode text)
  | Json.Integer number -> `Int number
  | Json.Boolean value -> `Bool value
  | Json.Array elements -> `List (List.map basic_of_json elements)
  | Json.Object members ->
      `Assoc
        (List.map
           (fun (name, value) -> (Text.encode name, basic_of_json value))
           members)

let same_value value thing =
  V.canonical (V.of_basic (basic_of_json value)) = V.canonical thing

let print_bytes bytes = V.hex bytes
let sign number = compare number 0
let json_set = S.read "data-forms.json"

let give_write_json (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let json_text = Text.encode (S.to_text vector.input) in
  match Json.read_json_text json_text with
  | Some value ->
      {
        S.result = None;
        values =
          S.object_
            [
              ( "canonical-byte-sequence",
                S.string (V.hex (Json.canonical_byte_sequence value)) );
            ];
      }
  | None -> Alcotest.failf "the input %S has no decoded JSON value" json_text

(* @verifies data-forms#{write-json-vector@r1, write-canonical-json@r1}
   The test decodes the JSON text of each vector of the group write-json and
   fails when the canonical byte sequence that the library writes for the
   value differs from the bytes of the vector. *)
let write_json_vectors =
  S.group json_set ~name:"write-json" ~form:"#write-json-vector@r1"
    give_write_json

let give_read_json (vector : Sinter_test_vectors.Test_vector_set.vector) =
  let bytes = V.of_hex (Text.encode (S.to_text vector.input)) in
  match Json.read_json_text bytes with
  | Some value ->
      { S.result = Some "valid"; values = S.object_ [ ("json-value", value) ] }
  | None -> { S.result = Some "invalid"; values = S.object_ [] }

(* @verifies data-forms#{read-json-vector@r1, read-json-text@r1}
   The test decodes the bytes of each vector of the group read-json and fails
   when the result, or the JSON value that it gives, differs from the result
   and the JSON value of the vector. *)
let read_json_vectors =
  S.group json_set ~name:"read-json" ~form:"#read-json-vector@r1" give_read_json

(* @verifies data-forms#write-canonical-json@r1
   The test fails when the canonical byte sequence of a generated JSON value
   differs from the one that the rules of the canonical form give in the
   model of the tests. *)
let canonical_byte_sequences_follow_the_rules =
  property ~count:1000
    ~name:"the canonical byte sequence of a JSON value follows the rules"
    ~print:V.print V.value_gen (fun thing ->
      Some (Json.canonical_byte_sequence (json_value thing)) = V.canonical thing)

(* @verifies data-forms#write-canonical-json@r1
   The string forms of the characters from U+0000 to U+001F are the five
   short escapes and `\u00` with two lowercase hex digits; the double quote
   and the backslash have short escapes; and `/`, U+007F, U+2028, U+FEFF, and
   U+1F600 stand as themselves. The test fails when the writer gives another
   string form for one of them. *)
let string_forms_follow_the_rules () =
  let control code =
    match code with
    | 0x08 -> "\\b"
    | 0x09 -> "\\t"
    | 0x0A -> "\\n"
    | 0x0C -> "\\f"
    | 0x0D -> "\\r"
    | code -> Printf.sprintf "\\u%04x" code
  in
  List.iter
    (fun code ->
      Alcotest.(check string)
        (Printf.sprintf "U+%04X" code)
        ("\"" ^ control code ^ "\"")
        (Json.canonical_byte_sequence
           (Json.string (text_of (String.make 1 (Char.chr code))))))
    (List.init 0x20 Fun.id);
  List.iter
    (fun (bytes, form) ->
      Alcotest.(check string)
        (V.hex bytes) form
        (Json.canonical_byte_sequence (Json.string (text_of bytes))))
    [
      ("\"", "\"\\\"\"");
      ("\\", "\"\\\\\"");
      ("/", "\"/\"");
      ("\x7f", "\"\x7f\"");
      ("\xe2\x80\xa8", "\"\xe2\x80\xa8\"");
      ("\xef\xbb\xbf", "\"\xef\xbb\xbf\"");
      ("\xf0\x9f\x98\x80", "\"\xf0\x9f\x98\x80\"");
    ]

let key_order_compares_utf_16_code_units =
  property ~count:1000
    ~name:"compare_keys orders texts by their UTF-16 code units"
    ~print:(fun (a, b) -> V.hex a ^ " / " ^ V.hex b)
    Gen.(pair V.text_gen V.text_gen)
    (fun (a, b) ->
      sign (Json.compare_keys (text_of a) (text_of b))
      = sign (V.compare_keys a b))

let key_order_is_a_total_order =
  property ~count:1000 ~name:"compare_keys is a total order"
    ~print:(fun (a, (b, c)) -> String.concat " / " (List.map V.hex [ a; b; c ]))
    Gen.(pair V.text_gen (pair V.text_gen V.text_gen))
    (fun (a, (b, c)) ->
      let compare x y = sign (Json.compare_keys (text_of x) (text_of y)) in
      compare a b = -compare b a
      && compare a b = 0 = String.equal a b
      && compare a a = 0
      && ((not (compare a b <= 0 && compare b c <= 0)) || compare a c <= 0))

let block_code_point_gen =
  Gen.oneof
    [
      Gen.map2
        (fun block offset -> 0x10000 + (block * 0x400) + offset)
        (Gen.int_range 0 63)
        (Gen.oneof_list [ 0; 1; 0x3FE; 0x3FF ]);
      Gen.oneof_list [ 0xD7FF; 0xE000; 0xFFFF; 0x10FFFF; 0x61 ];
    ]

let text_of_points points =
  let buffer = Buffer.create 8 in
  List.iter
    (fun point -> Buffer.add_utf_8_uchar buffer (Uchar.of_int point))
    points;
  Buffer.contents buffer

let print_points points =
  String.concat " " (List.map (Printf.sprintf "U+%04X") points)

(* @verifies data-forms#write-canonical-json@r1
   The canonical form writes the members of an object in key order. The test
   compares key order with the UTF-16 code units of the model at the code
   points next to the surrogates and fails when the two orders differ. *)
let key_order_holds_at_the_ends_of_blocks =
  property ~count:2000
    ~name:
      "compare_keys orders code points at the ends of each block of surrogates"
    ~print:(fun (a, b) -> print_points a ^ " / " ^ print_points b)
    Gen.(
      pair
        (list_size (int_range 1 2) block_code_point_gen)
        (list_size (int_range 1 2) block_code_point_gen))
    (fun (a, b) ->
      let a = text_of_points a and b = text_of_points b in
      sign (Json.compare_keys (text_of a) (text_of b))
      = sign (V.compare_keys a b))

let private_use = text_of "\xee\x80\x80"
let grinning = text_of "\xf0\x9f\x98\x80"

let key_order_and_canonical_order_differ_on_u_e000_and_u_1f600 () =
  Alcotest.(check bool)
    "U+1F600 comes before U+E000 in key order" true
    (Json.compare_keys grinning private_use < 0);
  Alcotest.(check bool)
    "the string of U+E000 comes before the string of U+1F600 in code point \
     order of the canonical forms"
    true
    (Json.compare_canonical (Json.string private_use) (Json.string grinning) < 0);
  Alcotest.(check bool)
    "a comes before ab in key order" true
    (Json.compare_keys (text_of "a") (text_of "ab") < 0)

let members_gen =
  Gen.(
    list_size (int_range 0 5)
      (pair (oneof [ V.text_gen; oneof_list [ "a"; "b"; "" ] ]) (int_range 0 3)))

let object_keeps_the_members_in_key_order =
  property ~count:1000
    ~name:"object_ refuses a repeated key and holds the members in key order"
    ~print:(fun members ->
      String.concat ", "
        (List.map
           (fun (name, value) -> Printf.sprintf "%s:%d" (V.hex name) value)
           members))
    members_gen
    (fun members ->
      let library =
        List.map
          (fun (name, value) -> (text_of name, Json.boolean (value mod 2 = 0)))
          members
      in
      let names = List.map fst members in
      let unique =
        List.length (List.sort_uniq String.compare names) = List.length names
      in
      match Json.object_ library with
      | None -> not unique
      | Some (Json.Object held) ->
          let held_names = List.map (fun (name, _) -> Text.encode name) held in
          unique
          && List.sort String.compare held_names
             = List.sort String.compare names
          && List.for_all
               (fun (name, value) ->
                 List.exists
                   (fun (held_name, held_value) ->
                     String.equal (Text.encode held_name) name
                     && Json.equal held_value (Json.boolean (value mod 2 = 0)))
                   held)
               members
          && List.for_all2
               (fun a b -> V.compare_keys a b < 0)
               (List.filteri
                  (fun index _ -> index < List.length held_names - 1)
                  held_names)
               (List.filteri (fun index _ -> index > 0) held_names)
      | Some _ -> false)

let integer_gen =
  Gen.oneof
    [
      Gen.oneof_list
        [
          Json.max_integer;
          Json.min_integer;
          Json.max_integer + 1;
          Json.min_integer - 1;
          0;
          max_int;
          min_int;
        ];
      Gen.int;
      Gen.int_range (-1000) 1000;
    ]

let integer_refuses_numbers_out_of_range =
  property ~count:1000
    ~name:"integer gives the integer when, and only when, it is in range"
    ~print:string_of_int integer_gen (fun number ->
      match Json.integer number with
      | Some (Json.Integer held) ->
          held = number
          && number >= -9007199254740991
          && number <= 9007199254740991
      | Some _ -> false
      | None -> number < -9007199254740991 || number > 9007199254740991)

let the_bounds_are_the_bounds_of_the_design () =
  Alcotest.(check int) "max_integer" 9007199254740991 Json.max_integer;
  Alcotest.(check int) "min_integer" (-9007199254740991) Json.min_integer

let constructors_give_their_values () =
  let check name want have =
    Alcotest.(check string) name want (Json.canonical_byte_sequence have)
  in
  check "string" "\"a\\n\"" (Json.string (text_of "a\n"));
  check "boolean" "false" (Json.boolean false);
  check "array" "[true,[]]" (Json.array [ Json.boolean true; Json.array [] ]);
  check "integer" "-5"
    (match Json.integer (-5) with
    | Some value -> value
    | None -> Alcotest.fail "no integer")

let pair_gen =
  Gen.oneof
    [
      Gen.map (fun value -> (value, value)) V.value_gen;
      Gen.pair V.value_gen V.value_gen;
      Gen.map
        (fun value ->
          ( value,
            match value with
            | V.Object members -> V.Object (List.rev members)
            | V.Array elements -> V.Array (List.rev elements)
            | other -> other ))
        V.value_gen;
    ]

let equal_holds_for_the_same_json_value =
  property ~count:1000
    ~name:
      "equal holds when, and only when, the canonical byte sequences are the \
       same"
    ~print:(fun (a, b) -> V.print a ^ " / " ^ V.print b)
    pair_gen
    (fun (a, b) ->
      Json.equal (json_value a) (json_value b) = (V.canonical a = V.canonical b))

let utf_8_code_points bytes =
  let rec go i points =
    if i >= String.length bytes then List.rev points
    else
      let decoded = String.get_utf_8_uchar bytes i in
      go
        (i + Uchar.utf_decode_length decoded)
        (Uchar.to_int (Uchar.utf_decode_uchar decoded) :: points)
  in
  go 0 []

let compare_canonical_follows_code_point_order =
  property ~count:1000
    ~name:
      "compare_canonical orders the canonical forms by their code points, as \
       the model of the tests does"
    ~print:(fun (a, b) -> V.print a ^ " / " ^ V.print b)
    pair_gen
    (fun (a, b) ->
      match (V.canonical a, V.canonical b) with
      | Some form_a, Some form_b ->
          sign (Json.compare_canonical (json_value a) (json_value b))
          = sign
              (List.compare Int.compare (utf_8_code_points form_a)
                 (utf_8_code_points form_b))
      | _ -> false)

let triple_gen =
  Gen.oneof
    [
      Gen.triple V.value_gen V.value_gen V.value_gen;
      Gen.map (fun (a, b) -> (a, b, a)) (Gen.pair V.value_gen V.value_gen);
      Gen.map (fun a -> (a, a, a)) V.value_gen;
    ]

let compare_canonical_is_a_total_order =
  property ~count:1000 ~name:"compare_canonical is a total order"
    ~print:(fun (a, b, c) -> String.concat " / " (List.map V.print [ a; b; c ]))
    triple_gen
    (fun (a, b, c) ->
      let a = json_value a and b = json_value b and c = json_value c in
      let compare x y = sign (Json.compare_canonical x y) in
      compare a b = -compare b a
      && compare a b = 0 = Json.equal a b
      && compare a a = 0
      && ((not (compare a b <= 0 && compare b c <= 0)) || compare a c <= 0))

let depth = 100_000

let deep_parts () =
  let kinds = Array.init depth (fun level -> level mod 3 = 1) in
  let prefix = Buffer.create (depth * 5) and suffix = Buffer.create depth in
  for level = depth - 1 downto 0 do
    Buffer.add_string prefix (if kinds.(level) then "{\"k\":" else "[")
  done;
  for level = 0 to depth - 1 do
    Buffer.add_char suffix (if kinds.(level) then '}' else ']')
  done;
  (kinds, Buffer.contents prefix, Buffer.contents suffix)

let deep_json () =
  let kinds, prefix, suffix = deep_parts () in
  let value = ref (Json.boolean true) in
  Array.iter
    (fun is_object ->
      if is_object then
        value :=
          match Json.object_ [ (text_of "k", !value) ] with
          | Some value -> value
          | None -> Alcotest.fail "no object"
      else value := Json.array [ !value ])
    kinds;
  (!value, prefix ^ "true" ^ suffix)

let deep_values_need_no_deep_stack () =
  let value, bytes = deep_json () in
  let other, _ = deep_json () in
  let written, equal, order =
    Small_stack.run (fun () ->
        ( Json.canonical_byte_sequence value,
          Json.equal value other,
          Json.compare_canonical value other ))
  in
  Alcotest.(check bool)
    "the canonical byte sequence" true
    (String.equal written bytes);
  Alcotest.(check bool) "equal" true equal;
  Alcotest.(check int) "compare_canonical" 0 order

let oracle_read bytes =
  match V.read bytes with
  | thing when V.canonical thing = Some bytes -> Some thing
  | _ -> None
  | exception _ -> None

let read_gives_back_each_json_value =
  property
    ~name:"read gives back each JSON value from its canonical byte sequence"
    ~print:V.print V.value_gen (fun thing ->
      match Json.read (Json.canonical_byte_sequence (json_value thing)) with
      | Some value -> same_value value thing
      | None -> false)

let canonical_corruption_gen =
  Gen.(
    V.value_gen >>= fun thing ->
    match V.canonical thing with
    | Some bytes -> V.corrupt_gen bytes
    | None -> return "")

let read_accepts_exactly_canonical_byte_sequences =
  property ~count:2000
    ~name:"read accepts a byte sequence when, and only when, it is canonical"
    ~print:print_bytes canonical_corruption_gen (fun bytes ->
      match (Json.read bytes, oracle_read bytes) with
      | Some value, Some thing ->
          same_value value thing
          && String.equal (Json.canonical_byte_sequence value) bytes
      | None, None -> true
      | _ -> false)

let read_refuses_byte_sequences_that_are_not_canonical () =
  List.iter
    (fun bytes ->
      Alcotest.(check bool)
        (String.escaped bytes) true
        (Option.is_none (Json.read bytes)))
    [
      "{\"a\":1,\"a\":2}";
      "{\"a\":1,\"b\":2,\"b\":3}";
      "{\"b\":1,\"a\":2}";
      "{\"\xee\x80\x80\":1,\"\xf0\x9f\x98\x80\":2}";
      " 1";
      " {}";
      "-0";
      "\"\\/\"";
      "\"\\u001F\"";
      "\"\\U001f\"";
    ];
  List.iter
    (fun bytes ->
      Alcotest.(check (option string))
        (String.escaped bytes) (Some bytes)
        (Option.map Json.canonical_byte_sequence (Json.read bytes)))
    [
      "{\"a\":1,\"b\":2}";
      "{\"\xf0\x9f\x98\x80\":2,\"\xee\x80\x80\":1}";
      "0";
      "\"/\"";
      "\"\\u001f\"";
    ]

let any_bytes_gen =
  Gen.oneof
    [
      Gen.string_size ~gen:Gen.char (Gen.int_range 0 24);
      Gen.string_size ~gen:V.byte_gen (Gen.int_range 0 24);
    ]

let read_answers_any_bytes =
  property ~count:2000 ~name:"read gives a value or nothing for any bytes"
    ~print:print_bytes any_bytes_gen (fun bytes ->
      match Json.read bytes with
      | Some value -> String.equal (Json.canonical_byte_sequence value) bytes
      | None -> Option.is_none (oracle_read bytes))

let deep_bytes_need_no_deep_stack () =
  let value, bytes = deep_json () in
  let _, prefix, _ = deep_parts () in
  let read, unclosed =
    Small_stack.run (fun () -> (Json.read bytes, Json.read (prefix ^ "true")))
  in
  Alcotest.(check bool)
    "the deep value" true
    (match read with Some read -> Json.equal read value | None -> false);
  Alcotest.(check bool) "the unclosed value" true (Option.is_none unclosed)

let escapes_of_control_characters_follow_the_string_forms () =
  List.iter
    (fun (code, format) ->
      let bytes =
        "\"" ^ String.make 1 '\\' ^ "u" ^ Printf.sprintf format code ^ "\""
      in
      let have = Json.read bytes and want = oracle_read bytes in
      Alcotest.(check bool)
        (Printf.sprintf "read of %s" bytes)
        true
        (match (have, want) with
        | Some value, Some thing -> same_value value thing
        | None, None -> true
        | _ -> false))
    (List.concat_map
       (fun code -> [ (code, format_of_string "%04x"); (code, "%04X") ])
       (List.init 0x21 Fun.id))

let prefix_gen =
  Gen.(
    V.value_gen >>= fun thing ->
    match V.canonical thing with
    | Some bytes ->
        map
          (fun cut -> String.sub bytes 0 (cut mod (String.length bytes + 1)))
          nat
    | None -> return "")

let read_answers_each_prefix =
  property ~count:2000
    ~name:
      "read gives a value or nothing for each prefix of a canonical byte \
       sequence" ~print:print_bytes prefix_gen (fun bytes ->
      match (Json.read bytes, oracle_read bytes) with
      | Some value, Some thing -> same_value value thing
      | None, None -> true
      | _ -> false)

let number_text_gen =
  Gen.map2
    (fun sign digits -> sign ^ digits)
    (Gen.oneof_list [ ""; "-" ])
    (Gen.string_size ~gen:(Gen.char_range '0' '9') (Gen.int_range 1 25))

let read_answers_each_number =
  property ~count:1000
    ~name:
      "read gives an integer for a decimal numeral when, and only when, it is \
       canonical" ~print:Fun.id number_text_gen (fun bytes ->
      match (Json.read bytes, oracle_read bytes) with
      | Some value, Some thing -> same_value value thing
      | None, None -> true
      | _ -> false)

let read_json_agrees bytes =
  match (Json.read_json_text bytes, V.json_value_of_bytes bytes) with
  | Some value, Some thing -> same_value value thing
  | None, None -> true
  | _ -> false

(* @verifies data-forms#read-json-text@r1
   The test writes generated JSON values as JSON texts with spaces, escape
   sequences, and members in any order, and fails when read_json_text gives
   "invalid" for them, or a JSON value other than the one written. *)
let read_json_text_gives_back_each_json_value =
  property ~count:1000
    ~name:"read_json_text gives back each JSON value from a JSON text of it"
    ~print:(fun (_, text) -> print_bytes text)
    Gen.(
      V.value_gen >>= fun thing ->
      map (fun text -> (thing, text)) (V.spelling_gen thing))
    (fun (thing, text) ->
      match Json.read_json_text text with
      | Some value -> same_value value thing
      | None -> false)

let spelled_value_gen = Gen.(V.value_gen >>= V.spelling_gen)

let spelled_thing_gen =
  Gen.oneof
    [
      Gen.(V.thing_gen >>= V.spelling_gen);
      Gen.(spelled_value_gen >>= V.corrupt_gen);
      Gen.(V.thing_gen >>= V.spelling_gen >>= V.corrupt_gen);
      Gen.map (fun text -> "\xef\xbb\xbf" ^ text) spelled_value_gen;
    ]

(* @verifies data-forms#read-json-text@r1
   The test gives JSON texts of things that are not JSON values, JSON texts
   changed by one byte, and JSON texts after a byte order mark, and fails
   when read_json_text gives "valid" for a byte sequence that has no decoded
   JSON value, "invalid" for one that has one, or another JSON value. *)
let read_json_text_takes_exactly_the_json_values =
  property ~count:2000
    ~name:
      "read_json_text gives a JSON value when, and only when, the byte \
       sequence has one"
    ~print:print_bytes spelled_thing_gen read_json_agrees

(* @verifies data-forms#read-json-text@r1
   The test gives any bytes and fails when read_json_text gives "valid" for
   a byte sequence that has no decoded JSON value, "invalid" for one that has
   one, or another JSON value. *)
let read_json_text_answers_any_bytes =
  property ~count:2000
    ~name:"read_json_text gives a value or nothing for any bytes"
    ~print:print_bytes any_bytes_gen read_json_agrees

(* @verifies data-forms#read-json-text@r1
   The test gives numbers of up to 25 digits, and fails when read_json_text
   gives "valid" for a number outside the range of integers, "invalid" for
   one inside it, or another integer. *)
let read_json_text_answers_each_number =
  property ~count:1000
    ~name:
      "read_json_text gives an integer for a number when, and only when, it \
       writes one"
    ~print:Fun.id number_text_gen read_json_agrees

(* @verifies data-forms#read-json-text@r1
   A number with a fraction or an exponent has no decoded JSON value, even
   when it writes a whole number, and `-0` decodes to 0. The test fails when
   read_json_text gives another answer for one of these numbers. *)
let numbers_with_fractions_or_exponents_give_nothing () =
  List.iter
    (fun (literal, want) ->
      Alcotest.(check (option string))
        literal want
        (Option.map Json.canonical_byte_sequence (Json.read_json_text literal)))
    [
      ("-0", Some "0");
      ("0", Some "0");
      ("9007199254740991", Some "9007199254740991");
      ("-9007199254740991", Some "-9007199254740991");
      ("9007199254740992", None);
      ("-9007199254740992", None);
      ("1.0", None);
      ("1e2", None);
      ("1E2", None);
      ("10e-1", None);
      ("-0.0", None);
      ("01", None);
      ("+1", None);
      ("-", None);
      ("1.", None);
      (".5", None);
      ("null", None);
      ("[null]", None);
      ("NaN", None);
      ("Infinity", None);
    ]

let deep_json_texts_need_no_deep_stack () =
  let value, bytes = deep_json () in
  let _, prefix, _ = deep_parts () in
  let spaced =
    String.concat ""
      (List.map
         (function
           | ('[' | '{' | ':') as char -> String.make 1 char ^ " \t"
           | (']' | '}') as char -> "\n" ^ String.make 1 char
           | char -> String.make 1 char)
         (List.of_seq (String.to_seq bytes)))
  in
  let read, read_spaced, unclosed =
    Small_stack.run (fun () ->
        ( Json.read_json_text bytes,
          Json.read_json_text ("\n" ^ spaced ^ "\r\n"),
          Json.read_json_text (prefix ^ "true") ))
  in
  let is_value = function
    | Some read -> Json.equal read value
    | None -> false
  in
  Alcotest.(check bool) "the deep value" true (is_value read);
  Alcotest.(check bool) "the deep value with spaces" true (is_value read_spaced);
  Alcotest.(check bool) "the unclosed value" true (Option.is_none unclosed)

(* @verifies data-forms#read-json-text@r1
   A `\u` escape sequence of a high surrogate writes a character only when a
   `\u` escape sequence of a low surrogate follows it directly. The test
   fails when read_json_text gives a JSON value for a string or member name
   whose high surrogate escape is followed by `\n`, `\U`, or `au` and four
   hex digits of a low surrogate, or gives no JSON value for a valid
   surrogate pair. *)
let high_surrogate_requires_backslash_u_for_low_surrogate () =
  List.iter
    (fun (label, bytes) ->
      Alcotest.(check bool)
        label true
        (Option.is_none (Json.read_json_text bytes)))
    [
      ("literal au then low surrogate digits", "\"\\ud800audc00\"");
      ("literal au then 0xDFFF digits", "\"\\ud800audfff\"");
      ("newline escape then low surrogate digits", "\"\\ud800\\ndc00\"");
      ("uppercase U escape then low surrogate digits", "\"\\ud800\\Udc00\"");
      ( "object key with literal au then low surrogate digits",
        "{\"\\ud800audc00\":1}" );
      ("a lone low surrogate", "\"\\udc00\"");
      ("a low surrogate before a high surrogate", "\"\\udc00\\ud800\"");
    ];
  Alcotest.(check (option string))
    "valid surrogate pair gives U+10000" (Some "\"\xf0\x90\x80\x80\"")
    (Option.map Json.canonical_byte_sequence
       (Json.read_json_text "\"\\ud800\\udc00\""))

let hex_of_bytes bytes =
  String.concat ""
    (List.map
       (fun char -> Printf.sprintf "%02x" (Char.code char))
       (List.of_seq (String.to_seq bytes)))

let hex_bytes_encode_gives_lowercase_digit_pairs =
  property ~count:1000
    ~name:
      "Hex_bytes.encode gives two lowercase hex digits for each byte, and \
       decode gives the bytes back"
    ~print:print_bytes
    (Gen.string_size ~gen:Gen.char (Gen.int_range 0 64))
    (fun bytes ->
      let text = Hex_bytes.encode bytes in
      String.equal (Text.encode text) (hex_of_bytes bytes)
      && Hex_bytes.decode text = Some bytes)

let is_hex_text digits =
  String.length digits mod 2 = 0
  && String.for_all
       (fun char ->
         (char >= '0' && char <= '9') || (char >= 'a' && char <= 'f'))
       digits

let near_hex_gen =
  Gen.string_size
    ~gen:
      (Gen.oneof
         [
           Gen.oneof_list (List.of_seq (String.to_seq "0123456789abcdef"));
           Gen.oneof_list
             (List.of_seq (String.to_seq "ABCDEFgG/:`@ \n-x\x00\x7f"));
         ])
    (Gen.int_range 0 12)

let hex_bytes_decode_takes_exactly_hex_texts =
  property ~count:2000
    ~name:
      "Hex_bytes.decode gives bytes when, and only when, the text is an even \
       number of lowercase hex digits" ~print:String.escaped near_hex_gen
    (fun digits ->
      match Hex_bytes.decode (text_of digits) with
      | Some bytes ->
          is_hex_text digits && String.equal (hex_of_bytes bytes) digits
      | None -> not (is_hex_text digits))

let json_of_text bytes =
  match Json.read_json_text bytes with
  | Some value -> value
  | None -> Alcotest.failf "no JSON value: %s" bytes

let hex_bytes_json_has_one_member_hex () =
  Alcotest.(check string)
    "to_json" "{\"hex\":\"00ff41\"}"
    (Json.canonical_byte_sequence (Hex_bytes.to_json "\x00\xffA"));
  Alcotest.(check string)
    "to_json of the empty byte sequence" "{\"hex\":\"\"}"
    (Json.canonical_byte_sequence (Hex_bytes.to_json ""));
  List.iter
    (fun (json_text, want) ->
      Alcotest.(check (option string))
        json_text want
        (Hex_bytes.of_json (json_of_text json_text)))
    [
      ("{\"hex\":\"00ff41\"}", Some "\x00\xffA");
      ("{\"hex\":\"\"}", Some "");
      ("{\"hex\":\"00FF\"}", None);
      ("{\"hex\":\"0\"}", None);
      ("{\"hex\":1}", None);
      ("{\"hex\":\"00\",\"x\":1}", None);
      ("{\"HEX\":\"00\"}", None);
      ("{}", None);
      ("\"00\"", None);
      ("1", None);
      ("true", None);
      ("[\"00\"]", None);
    ]

let hex_bytes_json_round_trips =
  property ~count:500
    ~name:"Hex_bytes.of_json gives back the bytes of Hex_bytes.to_json"
    ~print:print_bytes
    (Gen.string_size ~gen:Gen.char (Gen.int_range 0 64))
    (fun bytes -> Hex_bytes.of_json (Hex_bytes.to_json bytes) = Some bytes)

type record = { name : Text.t; size : int; tags : Text.t list option }

let record_decoder =
  Decode.object_
    (let open Decode in
     let+ name = required "name" string
     and+ size = required "size" integer
     and+ tags = optional "tags" (array string) in
     { name; size; tags })

let problem_text : Decode.problem -> string = function
  | Not_a_string -> "not a string"
  | Not_an_integer -> "not an integer"
  | Not_a_boolean -> "not a boolean"
  | Not_an_array -> "not an array"
  | Not_an_object -> "not an object"
  | Not_a_hex_text -> "not a hex text"
  | Missing_key key -> "missing " ^ Text.encode key
  | Unexpected_key key -> "unexpected " ^ Text.encode key
  | Invalid message -> "invalid: " ^ message

let step_text : Decode.step -> string = function
  | Key key -> Text.encode key
  | Index index -> Int.to_string index

let outcome decoder json_text =
  match Decode.run decoder (json_of_text json_text) with
  | Ok _ -> "ok"
  | Error { at; problem } ->
      String.concat "/" (List.map step_text at) ^ ": " ^ problem_text problem

let decode_objects_take_exactly_their_members () =
  let check json_text want =
    Alcotest.(check string) json_text want (outcome record_decoder json_text)
  in
  check "{\"name\":\"a\",\"size\":1}" "ok";
  check "{\"name\":\"a\",\"size\":1,\"tags\":[\"x\"]}" "ok";
  check "{\"size\":1}" ": missing name";
  check "{\"name\":\"a\"}" ": missing size";
  check "{\"name\":\"a\",\"size\":1,\"extra\":true}" ": unexpected extra";
  check "{\"a\":1,\"name\":\"a\",\"size\":1,\"z\":1}" ": unexpected a";
  check "{\"name\":1,\"size\":1}" "name: not a string";
  check "{\"name\":\"a\",\"size\":\"1\"}" "size: not an integer";
  check "{\"name\":\"a\",\"size\":1,\"tags\":\"x\"}" "tags: not an array";
  check "{\"name\":\"a\",\"size\":1,\"tags\":[\"x\",2]}" "tags/2: not a string";
  check "[]" ": not an object";
  check "{\"size\":true}" ": missing name";
  match
    Decode.run record_decoder (json_of_text "{\"name\":\"n\",\"size\":-3}")
  with
  | Ok { name; size; tags } ->
      Alcotest.(check string) "name" "n" (Text.encode name);
      Alcotest.(check int) "size" (-3) size;
      Alcotest.(check bool) "no tags" true (Option.is_none tags)
  | Error error -> Alcotest.fail (Decode.error_message error)

let decode_scalars_check_their_kinds () =
  let check name decoder json_text want =
    Alcotest.(check string) name want (outcome decoder json_text)
  in
  check "boolean" Decode.boolean "true" "ok";
  check "boolean of an integer" Decode.boolean "1" ": not a boolean";
  check "integer of a boolean" Decode.integer "true" ": not an integer";
  check "string of an array" Decode.string "[]" ": not a string";
  check "array of an object" (Decode.array Decode.value) "{}" ": not an array";
  check "value of anything" Decode.value "{\"a\":[1]}" "ok";
  check "hex bytes" Decode.hex_bytes "{\"hex\":\"0a\"}" "ok";
  check "hex bytes with uppercase" Decode.hex_bytes "{\"hex\":\"0A\"}"
    "hex: not a hex text";
  check "hex bytes of odd length" Decode.hex_bytes "{\"hex\":\"0\"}"
    "hex: not a hex text";
  check "hex bytes of an integer" Decode.hex_bytes "{\"hex\":1}"
    "hex: not a string";
  check "hex bytes with another member" Decode.hex_bytes
    "{\"hex\":\"\",\"n\":1}" ": unexpected n";
  check "hex bytes without hex" Decode.hex_bytes "{}" ": missing hex";
  Alcotest.(check (result string reject))
    "hex bytes gives the bytes" (Ok "\x0a\xff")
    (Result.map_error ignore
       (Decode.run Decode.hex_bytes (json_of_text "{\"hex\":\"0aff\"}")))

let kinds = [ "\"s\""; "1"; "true"; "[]"; "{}" ]

let decode_each_kind_checks_the_kind () =
  let check name decoder wants =
    List.iter2
      (fun json_text want ->
        Alcotest.(check string)
          (name ^ " of " ^ json_text)
          want
          (outcome decoder json_text))
      kinds wants
  in
  let not_ kind = ": not " ^ kind in
  check "string" Decode.string
    [ "ok"; not_ "a string"; not_ "a string"; not_ "a string"; not_ "a string" ];
  check "integer" Decode.integer
    [
      not_ "an integer";
      "ok";
      not_ "an integer";
      not_ "an integer";
      not_ "an integer";
    ];
  check "boolean" Decode.boolean
    [
      not_ "a boolean";
      not_ "a boolean";
      "ok";
      not_ "a boolean";
      not_ "a boolean";
    ];
  check "array"
    (Decode.array Decode.value)
    [ not_ "an array"; not_ "an array"; not_ "an array"; "ok"; not_ "an array" ];
  check "member"
    (Decode.member "a" Decode.value)
    [
      not_ "an object";
      not_ "an object";
      not_ "an object";
      not_ "an object";
      ": missing a";
    ];
  check "object_ empty"
    (Decode.object_ Decode.empty)
    [
      not_ "an object";
      not_ "an object";
      not_ "an object";
      not_ "an object";
      "ok";
    ];
  check "hex_bytes" Decode.hex_bytes
    [
      not_ "an object";
      not_ "an object";
      not_ "an object";
      not_ "an object";
      ": missing hex";
    ];
  List.iter
    (fun json_text ->
      Alcotest.(check string)
        ("hex_bytes of a member hex of " ^ json_text)
        (if json_text = "\"s\"" then "hex: not a hex text"
         else "hex: not a string")
        (outcome Decode.hex_bytes ("{\"hex\":" ^ json_text ^ "}"));
      Alcotest.(check (option string))
        ("Hex_bytes.of_json of " ^ json_text)
        None
        (Hex_bytes.of_json (json_of_text json_text)))
    kinds

let decode_empty_takes_only_the_empty_object () =
  let check json_text want =
    Alcotest.(check string)
      json_text want
      (outcome (Decode.object_ Decode.empty) json_text)
  in
  check "{}" "ok";
  check "{\"a\":1}" ": unexpected a";
  check "[]" ": not an object";
  Alcotest.(check string)
    "empty and a member" "ok"
    (outcome
       (Decode.object_
          Decode.(
            let+ () = empty and+ _ = required "a" integer in
            ()))
       "{\"a\":1}")

let kind_decoder : [ `Point of int | `Flag of bool ] Decode.decoder =
  let open Decode in
  let* kind = member "kind" string in
  match Text.encode kind with
  | "point" ->
      object_
        (let+ _ = required "kind" string and+ x = required "x" integer in
         `Point x)
  | "flag" ->
      object_
        (let+ _ = required "kind" string and+ on = required "on" boolean in
         `Flag on)
  | other -> fail ("unknown kind " ^ other)

let decode_chooses_a_decoder_from_one_member () =
  let check json_text want =
    Alcotest.(check string) json_text want (outcome kind_decoder json_text)
  in
  check "{\"kind\":\"point\",\"x\":1}" "ok";
  check "{\"kind\":\"flag\",\"on\":false}" "ok";
  check "{\"kind\":\"flag\",\"x\":1}" ": unexpected x";
  check "{\"kind\":\"box\"}" ": invalid: unknown kind box";
  check "{\"kind\":1}" "kind: not a string";
  check "{\"x\":1}" ": missing kind";
  check "1" ": not an object"

let decode_maps_and_checks_values () =
  let positive =
    Decode.check
      (fun number -> if number > 0 then Ok number else Error "not positive")
      Decode.integer
  in
  let doubled = Decode.map (fun number -> 2 * number) positive in
  Alcotest.(check string) "positive" "ok" (outcome positive "3");
  Alcotest.(check string)
    "not positive" ": invalid: not positive" (outcome positive "0");
  Alcotest.(check string)
    "not an integer" ": not an integer" (outcome positive "\"x\"");
  Alcotest.(check (result int reject))
    "doubled" (Ok 6)
    (Result.map_error ignore (Decode.run doubled (json_of_text "3")));
  Alcotest.(check string)
    "fail" ": invalid: no"
    (outcome (Decode.fail "no") "true")

let decode_messages_name_the_steps () =
  let message decoder json_text =
    match Decode.run decoder (json_of_text json_text) with
    | Ok _ -> "ok"
    | Error error -> Decode.error_message error
  in
  Alcotest.(check string)
    "nested" "In the member \"tags\", in element 2: the value is not a string"
    (message record_decoder "{\"name\":\"a\",\"size\":1,\"tags\":[\"x\",2]}");
  Alcotest.(check string)
    "at the root" "The object has the member \"x\", which is not allowed"
    (message record_decoder "{\"name\":\"a\",\"size\":1,\"x\":2}");
  Alcotest.(check string)
    "missing" "The object has no member \"name\""
    (message record_decoder "{\"size\":1}");
  List.iter
    (fun (problem, want) ->
      Alcotest.(check string)
        want want
        (Decode.error_message { at = []; problem }))
    [
      (Decode.Not_a_string, "The value is not a string");
      (Not_an_integer, "The value is not an integer");
      (Not_a_boolean, "The value is not a boolean");
      (Not_an_array, "The value is not an array");
      (Not_an_object, "The value is not an object");
      (Not_a_hex_text, "The string is not a hex text of lowercase digit pairs");
      (Missing_key (text_of "k"), "The object has no member \"k\"");
      ( Unexpected_key (text_of "k"),
        "The object has the member \"k\", which is not allowed" );
      (Invalid "the value is too large", "The value is too large");
    ];
  Alcotest.(check string)
    "an element at the root" "In element 1: the value is not a boolean"
    (message (Decode.array Decode.boolean) "[1]")

let decode_refuses_two_members_with_one_key () =
  Alcotest.check_raises "and+ with one key twice"
    (Invalid_argument "Sinter_json.Decode: two members with the same key")
    (fun () ->
      ignore
        Decode.(
          let+ _ = required "a" integer and+ _ = optional "a" string in
          ()));
  Alcotest.check_raises "a key that is not valid UTF-8"
    (Invalid_argument "Sinter_json.Decode: a key that is not valid UTF-8")
    (fun () -> ignore (Decode.required "\xff" Decode.integer))

let key_set_gen =
  Gen.(
    pair
      (list_size (int_range 0 4) (oneof_list [ "a"; "b"; "c"; "d" ]))
      (list_size (int_range 0 4) (oneof_list [ "a"; "b"; "c"; "d"; "e" ])))

let decode_object_takes_exactly_the_named_keys =
  property ~count:1000
    ~name:
      "object_ gives a value when, and only when, the object holds every \
       required key and no other key"
    ~print:(fun (required, held) ->
      String.concat "," required ^ " / " ^ String.concat "," held)
    key_set_gen
    (fun (required, held) ->
      let required = List.sort_uniq String.compare required
      and held = List.sort_uniq String.compare held in
      let members =
        List.fold_left
          (fun members key ->
            Decode.(
              let+ () = members and+ _ = required key boolean in
              ()))
          Decode.empty required
      and value =
        match
          Json.object_
            (List.map (fun key -> (text_of key, Json.boolean true)) held)
        with
        | Some value -> value
        | None -> Alcotest.fail "no object"
      in
      Result.is_ok (Decode.run (Decode.object_ members) value)
      = (required = held))

let object_of_size size =
  "{"
  ^ String.concat ","
      (List.init size (fun index ->
           Printf.sprintf
             "\"k%d\u{e9}\" : [ %d, -%d, true, false, \
              \"\\u00e9\\ud83d\\ude00x\", {\"a\":\"\\n\"} ]"
             (size - index) index index))
  ^ "}"

let array_of_size size =
  "["
  ^ String.concat ", "
      (List.init size (fun index ->
           Printf.sprintf "{ \"b\": %d, \"a\": \"t\\t\u{1f600}\" }" index))
  ^ "]"

let nested_of_size size = String.make size '[' ^ "1" ^ String.make size ']'

let decoded bytes =
  match Json.read_json_text bytes with
  | Some value -> value
  | None -> Alcotest.failf "no JSON value of size %d" (String.length bytes)

let the_work_grows_linearly () =
  List.iter
    (fun input ->
      Counted_work.check_growth ~margin:1.5 ~sizes:(2_000, 8_000) ~input
        Json.read_json_text;
      Counted_work.check_growth ~margin:1.5 ~sizes:(2_000, 8_000)
        ~input:(fun size -> decoded (input size))
        Json.canonical_byte_sequence;
      Counted_work.check_growth ~margin:1.5 ~sizes:(2_000, 8_000)
        ~input:(fun size -> Json.canonical_byte_sequence (decoded (input size)))
        Json.read;
      Counted_work.check_growth ~margin:1.5 ~sizes:(2_000, 8_000)
        ~input:(fun size -> (decoded (input size), decoded (input size)))
        (fun (a, b) -> Json.compare_canonical a b);
      Time_growth.check ~bound:10. ~size:2_000 ~input Json.read_json_text)
    [ object_of_size; array_of_size; nested_of_size ]

let vector_groups = [ write_json_vectors; read_json_vectors ]

let tests =
  S.tests "data-forms.json" vector_groups
  @ [
      S.covers "data-forms.json" json_set vector_groups;
      Alcotest.test_case "the string forms follow the rules" `Quick
        string_forms_follow_the_rules;
      Alcotest.test_case
        "key order and the order of canonical forms differ on U+E000 and \
         U+1F600"
        `Quick key_order_and_canonical_order_differ_on_u_e000_and_u_1f600;
      Alcotest.test_case "the bounds of the integers are those of the design"
        `Quick the_bounds_are_the_bounds_of_the_design;
      Alcotest.test_case "the constructors give their values" `Quick
        constructors_give_their_values;
      Alcotest.test_case "deep values need no deep stack" `Quick
        deep_values_need_no_deep_stack;
      Alcotest.test_case "deep byte sequences need no deep stack" `Quick
        deep_bytes_need_no_deep_stack;
      Alcotest.test_case "deep JSON texts need no deep stack" `Quick
        deep_json_texts_need_no_deep_stack;
      Alcotest.test_case "escapes of control characters follow the string forms"
        `Quick escapes_of_control_characters_follow_the_string_forms;
      Alcotest.test_case
        "numbers with a fraction or an exponent give no JSON value" `Quick
        numbers_with_fractions_or_exponents_give_nothing;
      Alcotest.test_case
        "a high surrogate escape requires a following \\u escape" `Quick
        high_surrogate_requires_backslash_u_for_low_surrogate;
      Alcotest.test_case "the JSON form of hex bytes has the one member hex"
        `Quick hex_bytes_json_has_one_member_hex;
      Alcotest.test_case "an object decoder takes exactly its members" `Quick
        decode_objects_take_exactly_their_members;
      Alcotest.test_case "the scalar decoders check the kind of the value"
        `Quick decode_scalars_check_their_kinds;
      Alcotest.test_case "each kind decoder checks each kind of value" `Quick
        decode_each_kind_checks_the_kind;
      Alcotest.test_case "the empty members take only the empty object" `Quick
        decode_empty_takes_only_the_empty_object;
      Alcotest.test_case "read refuses byte sequences that are not canonical"
        `Quick read_refuses_byte_sequences_that_are_not_canonical;
      Alcotest.test_case "a decoder can choose a decoder from one member" `Quick
        decode_chooses_a_decoder_from_one_member;
      Alcotest.test_case "map, check, and fail change what a decoder gives"
        `Quick decode_maps_and_checks_values;
      Alcotest.test_case "the message of a failure names its steps" `Quick
        decode_messages_name_the_steps;
      Alcotest.test_case "a decoder refuses two members with one key" `Quick
        decode_refuses_two_members_with_one_key;
      Alcotest.test_case
        "reading and writing JSON allocate memory that grows linearly" `Quick
        the_work_grows_linearly;
      canonical_byte_sequences_follow_the_rules;
      key_order_compares_utf_16_code_units;
      key_order_is_a_total_order;
      key_order_holds_at_the_ends_of_blocks;
      object_keeps_the_members_in_key_order;
      integer_refuses_numbers_out_of_range;
      equal_holds_for_the_same_json_value;
      compare_canonical_follows_code_point_order;
      compare_canonical_is_a_total_order;
      read_gives_back_each_json_value;
      read_accepts_exactly_canonical_byte_sequences;
      read_answers_any_bytes;
      read_answers_each_prefix;
      read_answers_each_number;
      read_json_text_gives_back_each_json_value;
      read_json_text_takes_exactly_the_json_values;
      read_json_text_answers_any_bytes;
      read_json_text_answers_each_number;
      hex_bytes_encode_gives_lowercase_digit_pairs;
      hex_bytes_decode_takes_exactly_hex_texts;
      hex_bytes_json_round_trips;
      decode_object_takes_exactly_the_named_keys;
    ]
