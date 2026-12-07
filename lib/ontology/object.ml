(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
module Json = Sinter_json
module Kind_word = Sinter_identifiers.Kind_word
module Slug_form = Sinter_identifiers.Slug_form
module Tag_word = Sinter_identifiers.Tag_word

type view =
  | Declared_item of {
      kind : Kind_word.t;
      name : Text.t;
      label : Text.t option;
      text : Text.t;
      deprecated : bool;
      about : Content_id.t;
      items : Content_id.t list;
      citations : Edge.t list;
    }
  | Example of {
      index : int;
      text : Text.t;
      about : Content_id.t;
      cites : Content_id.t list;
    }
  | Name of { name : Text.t }
  | Pin of { name : Text.t; label : Text.t }
  | Ext of { external_ref : Text.t }
  | Approval of {
      by : Text.t;
      judges : Content_id.t;
      revises : Content_id.t list;
    }
  | Decline of {
      by : Text.t;
      judges : Content_id.t;
      revises : Content_id.t list;
    }
  | Void of {
      by : Text.t;
      withdraws : Content_id.t;
      revises : Content_id.t list;
    }
  | Extension of { kind : Object_kind.t; v : int; edges : Edge.t list option }

type t = {
  json : Json.t;
  bytes : string;
  hash : Sinter_hashes.Hash.t;
  id : Content_id.t;
  kind : Object_kind.t;
  view : view;
}

let ( let* ) = Option.bind

let rec strictly_sorted previous = function
  | [] -> true
  | next :: rest ->
      Json.compare_canonical previous next < 0 && strictly_sorted next rest

let string_where pred = function
  | Json.String t when pred (Text.encode t) -> Some t
  | _ -> None

let any_string = string_where (fun _ -> true)

let required members key decode =
  let* value = Rules.find key members in
  decode value

let optional members key decode =
  match Rules.find key members with
  | None -> Some None
  | Some value -> Option.map Option.some (decode value)

let slug_or_full_name s = Slug_form.is_slug s || Slug_form.is_full_name s

(* @cites ontology#object-kind@r1
   Every array member and `edges` is a non-empty set: its elements stand in
   code point order of their canonical forms, with no duplicates. An absent
   member stands for the empty set. *)
let set_member members key element =
  match Rules.find key members with
  | None -> Some []
  | Some (Json.Array (first :: rest as elements))
    when strictly_sorted first rest ->
      Rules.all_map element elements
  | Some _ -> None

let edge_element = function
  | Json.Object [ (k, Json.String kind); (t, Json.String target) ]
    when String.equal (Text.encode k) "kind"
         && String.equal (Text.encode t) "to" ->
      let* kind = Edge.kind_of_string (Text.encode kind) in
      let* target = Content_id.of_string (Text.encode target) in
      Some { Edge.kind; target }
  | _ -> None

let edges_member members = set_member members "edges" edge_element

let status_words =
  List.map
    (fun word ->
      let w = Tag_word.to_string word in
      String.sub w 1 (String.length w - 1))
    [ Tag_word.Deprecated ]

let status_element = string_where (fun w -> List.mem w status_words)

type edge_rule = { edge : Edge.kind; target : Content_id.t -> bool }

let kind_in cores id =
  match Content_id.object_kind id with
  | Some (Object_kind.Core c) -> List.mem c cores
  | Some (Object_kind.Extension _) | None -> false

let identity = kind_in [ Name; Pin; Ext ]
let declared = kind_in [ Design; Spec; Schema; Req; Atom; Term; Decision ]

let withdrawable id =
  match Content_id.object_kind id with
  | Some kind -> Object_kind.is_withdrawable kind
  | None -> false

let edge_kind_equal a b =
  String.equal (Edge.kind_to_string a) (Edge.kind_to_string b)

let rule edge target = { edge; target }

let citation_rules =
  List.map
    (fun kind -> rule kind identity)
    [ Edge.Cites; Satisfies; Verifies; Refines; Supersedes ]

(* @cites ontology#object-kind@r1
   Each edge has a kind that the row allows and a target whose object kind
   the row allows for that kind of edge. *)
let edges_fit rules edges =
  List.for_all
    (fun (e : Edge.t) ->
      List.exists
        (fun r -> edge_kind_equal r.edge e.kind && r.target e.target)
        rules)
    edges

let targets kind edges =
  List.filter_map
    (fun (e : Edge.t) ->
      if edge_kind_equal e.kind kind then Some e.target else None)
    edges

(* @cites ontology#object-kind@r1
   Each `(1: ...)` kind of edge occurs exactly once. *)
let the_target kind edges =
  match targets kind edges with [ target ] -> Some target | _ -> None

let only_keys allowed members =
  List.for_all (fun (k, _) -> List.mem (Text.encode k) allowed) members

let hash_object json =
  let bytes = Json.canonical_byte_sequence json in
  (bytes, Sinter_hashes.Hash.compute bytes)

let one_json = Json.integer 1

let identity_json kind members =
  let* v = one_json in
  Some (Rules.object_of (("kind", Rules.string kind) :: ("v", v) :: members))

let name_id name =
  let* json = identity_json "name" [ ("name", Json.string name) ] in
  let _, hash = hash_object json in
  Some (Content_id.of_hash (Object_kind.core Name) hash)

let declared_view kind members =
  let base = [ "kind"; "v"; "edges"; "name"; "label"; "text"; "status" ] in
  if not (only_keys base members) then None
  else
    let* name =
      required members "name" (string_where (Rules.name_fits_kind kind))
    in
    let* label =
      match kind with
      | Kind_word.Term ->
          optional members "label" (string_where Slug_form.is_label)
      | _ ->
          let* l = required members "label" (string_where Slug_form.is_label) in
          Some (Some l)
    in
    let* text = required members "text" any_string in
    let* status = set_member members "status" status_element in
    let* edges = edges_member members in
    let* about_name = name_id name in
    let rules =
      rule Edge.About (Content_id.equal about_name)
      ::
      (match kind with
      | Kind_word.Spec -> [ rule Edge.Items (kind_in [ Name ]) ]
      | _ -> [])
      @ citation_rules
    in
    if not (edges_fit rules edges) then None
    else
      let* about = the_target Edge.About edges in
      Some
        (Declared_item
           {
             kind;
             name;
             label;
             text;
             deprecated = status <> [];
             about;
             items = targets Edge.Items edges;
             citations =
               List.filter
                 (fun (e : Edge.t) ->
                   not
                     (edge_kind_equal e.kind About
                     || edge_kind_equal e.kind Items))
                 edges;
           })

let example_view members =
  if not (only_keys [ "kind"; "v"; "edges"; "index"; "text" ] members) then None
  else
    let* index =
      required members "index" (function
        | Json.Integer i when i >= 1 -> Some i
        | _ -> None)
    in
    let* text = required members "text" any_string in
    let* edges = edges_member members in
    if
      not
        (edges_fit
           [ rule Edge.About (kind_in [ Name ]); rule Edge.Cites identity ]
           edges)
    then None
    else
      let* about = the_target Edge.About edges in
      Some (Example { index; text; about; cites = targets Edge.Cites edges })

let identity_view (core : Object_kind.core) members =
  match core with
  | Name ->
      if not (only_keys [ "kind"; "v"; "name" ] members) then None
      else
        let* name = required members "name" (string_where Slug_form.is_name) in
        Some (Name { name })
  | Pin ->
      if not (only_keys [ "kind"; "v"; "name"; "label" ] members) then None
      else
        let* name = required members "name" (string_where Slug_form.is_name) in
        let* label =
          required members "label" (string_where Slug_form.is_label)
        in
        Some (Pin { name; label })
  | _ ->
      if not (only_keys [ "kind"; "v"; "external-ref" ] members) then None
      else
        let* external_ref =
          required members "external-ref"
            (string_where Slug_form.is_external_ref)
        in
        Some (Ext { external_ref })

(* @cites ontology#{object-kind@r1, record@r1}
   A core record carries `by`, can carry `ts` and members that its row does not
   list, and carries no `agent`. *)
let record_view (core : Object_kind.core) members =
  if Option.is_some (Rules.find "agent" members) then None
  else
    let* by = required members "by" any_string in
    let* _ts = optional members "ts" any_string in
    let* edges = edges_member members in
    match core with
    | Void ->
        let* _reason = required members "reason" any_string in
        if
          not
            (edges_fit
               [
                 rule Edge.Withdraws withdrawable;
                 rule Edge.Revises (fun _ -> true);
               ]
               edges)
        then None
        else
          let* withdraws = the_target Edge.Withdraws edges in
          Some (Void { by; withdraws; revises = targets Edge.Revises edges })
    | _ ->
        let* _subject =
          optional members "subject" (string_where slug_or_full_name)
        in
        let* _reason =
          match core with
          | Decline -> optional members "reason" any_string
          | _ -> Some None
        in
        if
          not
            (edges_fit
               [
                 rule Edge.Judges declared;
                 rule Edge.Revises (kind_in [ Approval; Decline ]);
               ]
               edges)
        then None
        else
          let* judges = the_target Edge.Judges edges in
          let revises = targets Edge.Revises edges in
          Some
            (match core with
            | Decline -> Decline { by; judges; revises }
            | _ -> Approval { by; judges; revises })

(* @cites ontology#object-kind@r1
   An extension record holds an integer `v >= 1` and any other members. When
   `v` is 1, its `edges` is a set of edges whose kind is an
   `object-kind-word` and whose target is a content ID. *)
let extension_view kind v members =
  if v < 1 then None
  else if v = 1 then
    let* edges = edges_member members in
    Some (Extension { kind; v; edges = Some edges })
  else Some (Extension { kind; v; edges = None })

let core_view (core : Object_kind.core) members =
  match Object_kind.to_kind_word core with
  | Some kind -> declared_view kind members
  | None -> (
      match core with
      | Example -> example_view members
      | Name | Pin | Ext -> identity_view core members
      | _ -> record_view core members)

(* @cites ontology#{object-kind@r1, object@r1, content-hash@r1, content-id@r1}
   An object holds `kind` and an integer `v`, and no `id`. A core object holds
   `v` equal to 1 and meets its row; an extension record meets the
   extension-record rule. The content hash is the SHA-256 hash of the canonical
   byte sequence, and the content ID joins the object kind word, `:`, and the
   first 32 hex digits of that hash. *)
let of_json json =
  match json with
  | Json.Object members when Option.is_none (Rules.find "id" members) ->
      let* kind =
        required members "kind" (function
          | Json.String word -> Object_kind.of_string (Text.encode word)
          | _ -> None)
      in
      let* v =
        required members "v" (function Json.Integer v -> Some v | _ -> None)
      in
      let* view =
        match kind with
        | Object_kind.Core core ->
            if v = 1 then core_view core members else None
        | Object_kind.Extension _ -> extension_view kind v members
      in
      let bytes, hash = hash_object json in
      Some { json; bytes; hash; id = Content_id.of_hash kind hash; kind; view }
  | _ -> None

let of_bytes bytes =
  let* json = Json.read bytes in
  of_json json

let json o = o.json
let bytes o = o.bytes
let content_hash o = o.hash
let content_id o = o.id
let kind o = o.kind
let view o = o.view
let compare a b = Json.compare_canonical a.json b.json
let equal a b = Json.equal a.json b.json

let edges_members first rest =
  [
    ( "edges",
      Json.array
        (List.map Edge.to_json (List.sort_uniq Edge.compare (first :: rest))) );
  ]

let optional_member key = function
  | Some value -> [ (key, Json.string value) ]
  | None -> []

let build kind members =
  let* v = one_json in
  of_json (Rules.object_of (("kind", Rules.string kind) :: ("v", v) :: members))

let name n = build "name" [ ("name", Json.string n) ]

let pin ~name ~label =
  build "pin" [ ("name", Json.string name); ("label", Json.string label) ]

let ext ~external_ref =
  build "ext" [ ("external-ref", Json.string external_ref) ]

let edges_to kind targets =
  List.map (fun target -> { Edge.kind; target }) targets

let is_citation (e : Edge.t) = Option.is_some (Citation.of_edge_kind e.kind)

let declared_item ~kind ~name ~label ~text ~deprecated ~items ~citations =
  if not (List.for_all is_citation citations) then None
  else
    let* about = name_id name in
    build (Kind_word.to_string kind)
      ([ ("name", Json.string name); ("text", Json.string text) ]
      @ optional_member "label" label
      @ (if deprecated then
           [ ("status", Json.array (List.map Rules.string status_words)) ]
         else [])
      @ edges_members
          { Edge.kind = About; target = about }
          (edges_to Items items @ citations))

let example ~parent_name ~index ~text ~cites =
  if not (Slug_form.is_name (Text.encode parent_name)) then None
  else
    let* about = name_id parent_name in
    let* index = Json.integer index in
    build "example"
      ([ ("index", index); ("text", Json.string text) ]
      @ edges_members
          { Edge.kind = About; target = about }
          (edges_to Cites cites))

let judgment kind ~by ~judges ~revises ~extra =
  build kind
    ((("by", Json.string by) :: extra)
    @ edges_members
        { Edge.kind = Judges; target = judges }
        (edges_to Revises revises))

let approval ~by ~judges ~revises ?subject ?ts () =
  judgment "approval" ~by ~judges ~revises
    ~extra:(optional_member "subject" subject @ optional_member "ts" ts)

let decline ~by ~judges ~revises ?reason ?subject ?ts () =
  judgment "decline" ~by ~judges ~revises
    ~extra:
      (optional_member "reason" reason
      @ optional_member "subject" subject
      @ optional_member "ts" ts)

let void ~by ~reason ~withdraws ~revises ?ts () =
  build "void"
    ([ ("by", Json.string by); ("reason", Json.string reason) ]
    @ optional_member "ts" ts
    @ edges_members
        { Edge.kind = Withdraws; target = withdraws }
        (edges_to Revises revises))
