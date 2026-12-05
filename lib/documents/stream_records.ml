(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_paths
open Sinter_identifiers
open Sinter_ontology
open Sinter_findings
module Json = Sinter_json
module Decode = Json.Decode
module Code_parse = Sinter_documents_extract.Code_parse

let key s = Tree_helpers.text_of_valid_utf8 s

module Example_key_map = Map.Make (struct
  type t = int * int

  let compare (a1, a2) (b1, b2) =
    let c = Int.compare a1 b1 in
    if c <> 0 then c else Int.compare a2 b2
end)

let json_int n =
  match Json.integer n with
  | Some v -> v
  | None -> invalid_arg "integer out of JSON range"

let json_object members =
  let pairs = List.map (fun (k, v) -> (key k, v)) members in
  match Json.object_ pairs with
  | Some o -> o
  | None -> invalid_arg "duplicate JSON object key"

let json_string s = Json.string (key s)

let valid_pos (p : Lines.position) =
  p.line >= 1 && p.line <= Json.max_integer && p.column >= 1
  && p.column <= Json.max_integer

let valid_pos_pair (at : Lines.position) (after : Lines.position) =
  valid_pos at && valid_pos after && Tree_helpers.compare_position at after <= 0

let valid_slice (s : Text.slice) =
  s.from >= 0 && s.to_ >= s.from && s.to_ <= Json.max_integer

let pos_to_json (p : Lines.position) =
  if not (valid_pos p) then invalid_arg "invalid position"
  else json_object [ ("line", json_int p.line); ("column", json_int p.column) ]

let slice_to_json (s : Text.slice) =
  if not (valid_slice s) then invalid_arg "invalid slice"
  else json_object [ ("from", json_int s.from); ("to", json_int s.to_) ]

let pos_decoder =
  let open Decode in
  object_
    (let+ line = required "line" integer
     and+ column = required "column" integer in
     { Lines.line; column })
  |> check (fun p -> if valid_pos p then Ok p else Error "invalid position")

let slice_decoder =
  let open Decode in
  object_
    (let+ from = required "from" integer and+ to_ = required "to" integer in
     { Text.from; to_ })
  |> check (fun s -> if valid_slice s then Ok s else Error "invalid slice")

let slot_decoder =
  Decode.string
  |> Decode.check (fun t ->
      match Slot_name.of_text t with
      | Some s -> Ok s
      | None -> Error "invalid tree slot name")

let path_decoder =
  Decode.string
  |> Decode.check (fun t ->
      match Path.of_text t with
      | Ok p -> Ok p
      | Error _ -> Error "invalid valid path")

let content_id_decoder =
  Decode.string
  |> Decode.check (fun t ->
      match Content_id.of_string (Text.encode t) with
      | Some id -> Ok id
      | None -> Error "invalid content id")

let hash_decoder =
  Decode.string
  |> Decode.check (fun t ->
      match Sinter_hashes.Hash.validate (Text.encode t) with
      | Some h -> Ok h
      | None -> Error "invalid SHA-256 hash")

let kind_word_decoder =
  Decode.string
  |> Decode.check (fun t ->
      match Kind_word.of_string (Text.encode t) with
      | Some kw -> Ok kw
      | None -> Error "invalid declared-item kind")

let object_decoder =
  Decode.value
  |> Decode.check (fun v ->
      match Object.of_json v with
      | Some o -> Ok o
      | None -> Error "invalid canonical object")

let subject_decoder =
  Decode.string
  |> Decode.check (fun t ->
      match Subject.of_text t with
      | Ok s -> Ok s
      | Error _ -> Error "invalid finding subject")

let class_slug_decoder =
  Decode.string
  |> Decode.check (fun t ->
      match Class_slug.of_text t with
      | Some c -> Ok c
      | None -> Error "invalid finding class slug")

let is_hex_lower c = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')

let is_hash_prefix s =
  let n = String.length s in
  if n < 8 || n > 64 then false
  else
    let rec go i = i >= n || (is_hex_lower s.[i] && go (i + 1)) in
    go 0

let cid_is_core_kind core id =
  match Content_id.object_kind id with
  | Some k -> Object_kind.equal k (Object_kind.core core)
  | None -> false

let cid_is_declared id =
  match Content_id.object_kind id with
  | Some k -> Object_kind.is_declared_item k
  | None -> false

let cid_matches_kind_word kw id =
  cid_is_core_kind (Object_kind.of_kind_word kw) id

let parse_test_id ~path text =
  let prefix = Text.encode (Path.to_text path) ^ "#" in
  let s = Text.encode text in
  if not (String.starts_with ~prefix s) then None
  else
    let plen = String.length prefix in
    let rest = String.sub s plen (String.length s - plen) in
    let rlen = String.length rest in
    if rlen = 0 || rest.[0] < '1' || rest.[0] > '9' then None
    else if not (String.for_all (fun c -> c >= '0' && c <= '9') rest) then None
    else
      match int_of_string_opt rest with
      | Some k when k <= Json.max_integer -> Some k
      | _ -> None

module Declared_item = struct
  type t = {
    tree : Slot_name.t;
    kind : Kind_word.t;
    name : Text.t;
    file : Path.t;
    at : Lines.position;
    after : Lines.position;
    declaration_span : Text.slice;
    content_id : Content_id.t;
    content_hash : Sinter_hashes.Hash.t;
    object_ : Object.t;
    deprecated : bool;
    slug_owner : bool;
    design : (Text.t * Content_id.t) option;
    specification : (Text.t * Content_id.t) option;
  }

  let validate (r : t) =
    if not (valid_pos_pair r.at r.after) then
      Error "at and after positions are invalid or inverted"
    else if not (valid_slice r.declaration_span) then
      Error "invalid declaration-span"
    else if not (Content_id.equal r.content_id (Object.content_id r.object_))
    then Error "content-id does not match object"
    else if
      not
        (String.equal
           (r.content_hash :> string)
           (Object.content_hash r.object_ :> string))
    then Error "content-hash does not match object"
    else
      match Object.view r.object_ with
      | Object.Declared_item v ->
          if v.kind <> r.kind then Error "kind does not match object"
          else if not (Text.equal v.name r.name) then
            Error "name does not match object"
          else if v.deprecated <> r.deprecated then
            Error "deprecated does not match object"
          else
            let name_str = Text.encode r.name in
            let slug_owner_ok =
              match r.kind with
              | Kind_word.Design -> r.slug_owner
              | Kind_word.Spec ->
                  (not r.slug_owner)
                  || (Option.is_none r.design && Slug_form.is_slug name_str)
              | _ -> not r.slug_owner
            in
            let design_ok =
              match r.design with
              | None -> true
              | Some (d_name, d_id) ->
                  let d_str = Text.encode d_name in
                  cid_is_core_kind Object_kind.Design d_id
                  && String.starts_with ~prefix:(d_str ^ "#") name_str
            in
            let spec_ok =
              match r.specification with
              | None -> true
              | Some (s_name, s_id) -> (
                  let s_str = Text.encode s_name in
                  r.kind <> Kind_word.Design && r.kind <> Kind_word.Spec
                  && r.kind <> Kind_word.Decision
                  && cid_is_core_kind Object_kind.Spec s_id
                  &&
                  match r.design with
                  | Some (d_name, _) ->
                      let d_str = Text.encode d_name in
                      Slug_form.is_full_name s_str
                      && String.starts_with ~prefix:(d_str ^ "#") s_str
                  | None ->
                      Slug_form.is_slug s_str
                      && String.starts_with ~prefix:(s_str ^ "#") name_str)
            in
            if not slug_owner_ok then Error "invalid slug-owner for kind"
            else if not design_ok then Error "invalid design containment"
            else if not spec_ok then Error "invalid specification containment"
            else Ok r
      | _ -> Error "object is not a declared item"

  let of_tree ~tree analysis =
    let items = Tree.items analysis in
    let item_arr = Array.of_list items in
    List.map
      (fun (it : Tree.declared_item) ->
        let design =
          Option.map
            (fun idx ->
              let d = item_arr.(idx - 1) in
              (d.name, Object.content_id d.object_))
            it.design
        in
        let specification =
          Option.map
            (fun idx ->
              let s = item_arr.(idx - 1) in
              (s.name, Object.content_id s.object_))
            it.specification
        in
        {
          tree;
          kind = it.kind;
          name = it.name;
          file = it.file;
          at = it.at;
          after = it.after;
          declaration_span = it.declaration_span;
          content_id = Object.content_id it.object_;
          content_hash = Object.content_hash it.object_;
          object_ = it.object_;
          deprecated = it.deprecated;
          slug_owner = it.slug_owner;
          design;
          specification;
        })
      items

  let to_json r =
    match validate r with
    | Error msg -> invalid_arg ("Stream_records.Declared_item.to_json: " ^ msg)
    | Ok r ->
        let opt_design =
          match r.design with
          | None -> []
          | Some (d_name, d_id) ->
              [
                ("design", Json.string d_name);
                ("design-id", Content_id.to_json d_id);
              ]
        in
        let opt_spec =
          match r.specification with
          | None -> []
          | Some (s_name, s_id) ->
              [
                ("specification", Json.string s_name);
                ("specification-id", Content_id.to_json s_id);
              ]
        in
        json_object
          ([
             ("tree", Json.string (Slot_name.to_text r.tree));
             ("kind", json_string (Kind_word.to_string r.kind));
             ("name", Json.string r.name);
             ("file", Json.string (Path.to_text r.file));
             ("at", pos_to_json r.at);
             ("after", pos_to_json r.after);
             ("declaration-span", slice_to_json r.declaration_span);
             ("content-id", Content_id.to_json r.content_id);
             ("content-hash", json_string (r.content_hash :> string));
             ("object", Object.json r.object_);
             ("deprecated", Json.boolean r.deprecated);
             ("slug-owner", Json.boolean r.slug_owner);
           ]
          @ opt_design @ opt_spec)

  let decoder =
    let open Decode in
    object_
      (let+ tree = required "tree" slot_decoder
       and+ kind = required "kind" kind_word_decoder
       and+ name = required "name" string
       and+ file = required "file" path_decoder
       and+ at = required "at" pos_decoder
       and+ after = required "after" pos_decoder
       and+ declaration_span = required "declaration-span" slice_decoder
       and+ content_id = required "content-id" content_id_decoder
       and+ content_hash = required "content-hash" hash_decoder
       and+ object_ = required "object" object_decoder
       and+ deprecated = required "deprecated" boolean
       and+ slug_owner = required "slug-owner" boolean
       and+ design_name = optional "design" string
       and+ design_id = optional "design-id" content_id_decoder
       and+ spec_name = optional "specification" string
       and+ spec_id = optional "specification-id" content_id_decoder in
       ( tree,
         kind,
         name,
         file,
         at,
         after,
         declaration_span,
         content_id,
         content_hash,
         object_,
         deprecated,
         slug_owner,
         design_name,
         design_id,
         spec_name,
         spec_id ))
    |> check
         (fun
           ( tree,
             kind,
             name,
             file,
             at,
             after,
             declaration_span,
             content_id,
             content_hash,
             object_,
             deprecated,
             slug_owner,
             design_name,
             design_id,
             spec_name,
             spec_id )
         ->
           match ((design_name, design_id), (spec_name, spec_id)) with
           | (Some _, None | None, Some _), _ ->
               Error "design and design-id must appear together"
           | _, (Some _, None | None, Some _) ->
               Error "specification and specification-id must appear together"
           | (dn, di), (sn, si) ->
               let design =
                 match (dn, di) with
                 | Some n, Some id -> Some (n, id)
                 | _ -> None
               in
               let specification =
                 match (sn, si) with
                 | Some n, Some id -> Some (n, id)
                 | _ -> None
               in
               validate
                 {
                   tree;
                   kind;
                   name;
                   file;
                   at;
                   after;
                   declaration_span;
                   content_id;
                   content_hash;
                   object_;
                   deprecated;
                   slug_owner;
                   design;
                   specification;
                 })

  let of_json value = Decode.run decoder value
end

module Example = struct
  type t = {
    tree : Slot_name.t;
    of_ : Content_id.t;
    index : int;
    content_id : Content_id.t;
    object_ : Object.t;
  }

  let validate (r : t) =
    if not (cid_is_declared r.of_) then
      Error "of must be a declared-item content id"
    else if not (Content_id.equal r.content_id (Object.content_id r.object_))
    then Error "content-id does not match object"
    else
      match Object.view r.object_ with
      | Object.Example v ->
          if v.index <> r.index then Error "index does not match object"
          else Ok r
      | _ -> Error "object is not an example"

  let of_tree ~tree analysis =
    let item_arr = Array.of_list (Tree.items analysis) in
    List.map
      (fun (ex : Tree.example) ->
        let parent = item_arr.(ex.of_item - 1) in
        {
          tree;
          of_ = Object.content_id parent.object_;
          index = ex.index;
          content_id = Object.content_id ex.object_;
          object_ = ex.object_;
        })
      (Tree.examples analysis)

  let to_json r =
    match validate r with
    | Error msg -> invalid_arg ("Stream_records.Example.to_json: " ^ msg)
    | Ok r ->
        json_object
          [
            ("tree", Json.string (Slot_name.to_text r.tree));
            ("of", Content_id.to_json r.of_);
            ("index", json_int r.index);
            ("content-id", Content_id.to_json r.content_id);
            ("object", Object.json r.object_);
          ]

  let decoder =
    let open Decode in
    object_
      (let+ tree = required "tree" slot_decoder
       and+ of_ = required "of" content_id_decoder
       and+ index = required "index" integer
       and+ content_id = required "content-id" content_id_decoder
       and+ object_ = required "object" object_decoder in
       { tree; of_; index; content_id; object_ })
    |> check validate

  let of_json value = Decode.run decoder value
end

module Site = struct
  type t = { tree : Slot_name.t; file : Path.t; lines : Text.slice list }

  let validate (r : t) =
    let rec check_ordered prev = function
      | [] -> true
      | (s : Text.slice) :: rest ->
          valid_slice s && prev.Text.to_ <= s.from
          && (prev.from < s.from || prev.to_ < s.to_)
          && check_ordered s rest
    in
    match r.lines with
    | [] -> Error "site lines must not be empty"
    | first :: rest ->
        if valid_slice first && check_ordered first rest then Ok r
        else Error "invalid or unordered site lines"

  let of_tree ~tree analysis =
    List.map
      (fun (s : Tree.site) -> { tree; file = s.file; lines = s.lines })
      (Tree.sites analysis)

  let to_json r =
    match validate r with
    | Error msg -> invalid_arg ("Stream_records.Site.to_json: " ^ msg)
    | Ok r ->
        json_object
          [
            ("tree", Json.string (Slot_name.to_text r.tree));
            ("file", Json.string (Path.to_text r.file));
            ("lines", Json.array (List.map slice_to_json r.lines));
          ]

  let decoder =
    let open Decode in
    object_
      (let+ tree = required "tree" slot_decoder
       and+ file = required "file" path_decoder
       and+ lines = required "lines" (array slice_decoder) in
       { tree; file; lines })
    |> check validate

  let of_json value = Decode.run decoder value
end

module Edge = struct
  type source =
    | Declared of Content_id.t
    | Example of { id : Content_id.t; parent_id : Content_id.t }
    | Site
    | Test of Text.t
    | No_source

  type cited =
    | Cited_declared of { id : Content_id.t; item_kind : Kind_word.t }
    | Cited_external of Text.t
    | No_cited

  type t = {
    tree : Slot_name.t;
    kind : Citation.kind;
    file : Path.t;
    at : Lines.position;
    after : Lines.position;
    span : Text.slice;
    to_ : Content_id.t;
    target_name : Text.t option;
    target_label : Text.t option;
    fits : bool;
    source : source;
    cited : cited;
    subject : Subject.t;
  }

  let kind_to_string = function
    | Citation.Cites -> "cites"
    | Citation.Satisfies -> "satisfies"
    | Citation.Verifies -> "verifies"
    | Citation.Refines -> "refines"
    | Citation.Supersedes -> "supersedes"

  let kind_decoder =
    Decode.string
    |> Decode.check (fun t ->
        match Text.encode t with
        | "cites" -> Ok Citation.Cites
        | "satisfies" -> Ok Citation.Satisfies
        | "verifies" -> Ok Citation.Verifies
        | "refines" -> Ok Citation.Refines
        | "supersedes" -> Ok Citation.Supersedes
        | _ -> Error "invalid citation edge kind")

  let validate (r : t) =
    if not (valid_pos_pair r.at r.after) then
      Error "at and after positions are invalid or inverted"
    else if not (valid_slice r.span) then Error "invalid span"
    else
      let target_ok =
        match Content_id.object_kind r.to_ with
        | Some (Object_kind.Core Object_kind.Pin) -> (
            match (r.target_name, r.target_label, r.cited) with
            | Some tn, Some tl, (Cited_declared _ | No_cited) -> (
                match Object.pin ~name:tn ~label:tl with
                | Some obj -> Content_id.equal r.to_ (Object.content_id obj)
                | None -> false)
            | _ -> false)
        | Some (Object_kind.Core Object_kind.Name) -> (
            match (r.target_name, r.target_label, r.cited) with
            | Some tn, None, (Cited_declared _ | No_cited) -> (
                match Object.name tn with
                | Some obj -> Content_id.equal r.to_ (Object.content_id obj)
                | None -> false)
            | _ -> false)
        | Some (Object_kind.Core Object_kind.Ext) -> (
            match (r.target_name, r.target_label, r.cited) with
            | None, None, Cited_external ext -> (
                match Object.ext ~external_ref:ext with
                | Some obj -> Content_id.equal r.to_ (Object.content_id obj)
                | None -> false)
            | _ -> false)
        | _ -> false
      in
      let source_ok, ont_source =
        match r.source with
        | Declared id -> (
            match Content_id.object_kind id with
            | Some (Object_kind.Core c) -> (
                match Object_kind.to_kind_word c with
                | Some kw -> (true, Some (Citation.Declared kw))
                | None -> (false, None))
            | _ -> (false, None))
        | Example { id; parent_id } ->
            ( cid_is_core_kind Object_kind.Example id
              && cid_is_declared parent_id,
              Some Citation.Example )
        | Site -> (true, Some Citation.Site)
        | Test tid ->
            (Option.is_some (parse_test_id ~path:r.file tid), Some Citation.Test)
        | No_source -> (true, None)
      in
      let cited_ok, ont_cited =
        match r.cited with
        | Cited_declared { id; item_kind } ->
            ( cid_matches_kind_word item_kind id,
              Some (Citation.Declared_item item_kind) )
        | Cited_external _ -> (true, Some Citation.External)
        | No_cited -> (true, None)
      in
      let expected_fits =
        match (ont_source, ont_cited) with
        | Some source, Some cited -> Citation.fits r.kind ~source ~cited
        | _ -> false
      in
      let expected_subject =
        match r.source with
        | Declared scid | Example { id = scid; _ } ->
            Content_id.to_string scid ^ " " ^ kind_to_string r.kind ^ " "
            ^ Content_id.to_string r.to_
        | Site | Test _ | No_source ->
            Printf.sprintf "%s@L%dC%d"
              (Text.encode (Path.to_text r.file))
              r.at.line r.at.column
      in
      if not target_ok then Error "target metadata disagrees with to"
      else if not source_ok then Error "invalid source"
      else if not cited_ok then Error "invalid cited item"
      else if not (Bool.equal r.fits expected_fits) then
        Error "fits disagrees with edge kind, source, and cited item"
      else if
        not
          (String.equal
             (Text.encode (Subject.to_text r.subject))
             expected_subject)
      then Error "subject disagrees with edge source and position"
      else Ok r

  let of_tree ~tree analysis =
    let item_arr = Array.of_list (Tree.items analysis) in
    let test_arr = Array.of_list (Tree.tests analysis) in
    let ex_map =
      List.fold_left
        (fun m (ex : Tree.example) ->
          Example_key_map.add (ex.of_item, ex.index) ex.object_ m)
        Example_key_map.empty (Tree.examples analysis)
    in
    List.map
      (fun (e : Tree.edge) ->
        let source =
          match e.source with
          | None -> No_source
          | Some (Tree.Source_item idx) ->
              Declared (Object.content_id item_arr.(idx - 1).object_)
          | Some (Tree.Source_example { of_item; index }) ->
              let parent_id =
                Object.content_id item_arr.(of_item - 1).object_
              in
              let id =
                Object.content_id (Example_key_map.find (of_item, index) ex_map)
              in
              Example { id; parent_id }
          | Some (Tree.Source_site _) -> Site
          | Some (Tree.Source_test idx) -> Test test_arr.(idx - 1).test_id
        in
        let cited =
          match e.cited with
          | None -> No_cited
          | Some (Tree.Cited_item idx) ->
              let it = item_arr.(idx - 1) in
              Cited_declared
                { id = Object.content_id it.object_; item_kind = it.kind }
          | Some (Tree.Cited_external ext) -> Cited_external ext
        in
        {
          tree;
          kind = e.kind;
          file = e.file;
          at = e.at;
          after = e.after;
          span = e.span;
          to_ = e.target;
          target_name = e.target_name;
          target_label = e.target_label;
          fits = e.fits;
          source;
          cited;
          subject = e.subject;
        })
      (Tree.edges analysis)

  let to_json r =
    match validate r with
    | Error msg -> invalid_arg ("Stream_records.Edge.to_json: " ^ msg)
    | Ok r ->
        let target_fields =
          (match r.target_name with
            | Some tn -> [ ("target-name", Json.string tn) ]
            | None -> [])
          @
          match r.target_label with
          | Some tl -> [ ("target-label", Json.string tl) ]
          | None -> []
        in
        let source_fields =
          match r.source with
          | Declared id ->
              [
                ("source-kind", json_string "declared");
                ("source-id", Content_id.to_json id);
              ]
          | Example { id; parent_id } ->
              [
                ("source-kind", json_string "example");
                ("source-id", Content_id.to_json id);
                ("source-parent-id", Content_id.to_json parent_id);
              ]
          | Site -> [ ("source-kind", json_string "site") ]
          | Test tid ->
              [
                ("source-kind", json_string "test");
                ("source-id", Json.string tid);
              ]
          | No_source -> [ ("source-kind", json_string "none") ]
        in
        let cited_fields =
          match r.cited with
          | Cited_declared { id; item_kind } ->
              [
                ("cited-kind", json_string "declared");
                ("cited-id", Content_id.to_json id);
                ("cited-item-kind", json_string (Kind_word.to_string item_kind));
              ]
          | Cited_external ext ->
              [
                ("cited-kind", json_string "external");
                ("cited-id", Json.string ext);
              ]
          | No_cited -> [ ("cited-kind", json_string "none") ]
        in
        json_object
          ([
             ("tree", Json.string (Slot_name.to_text r.tree));
             ("kind", json_string (kind_to_string r.kind));
             ("file", Json.string (Path.to_text r.file));
             ("at", pos_to_json r.at);
             ("after", pos_to_json r.after);
             ("span", slice_to_json r.span);
             ("to", Content_id.to_json r.to_);
             ("fits", Json.boolean r.fits);
             ("subject", Json.string (Subject.to_text r.subject));
           ]
          @ target_fields @ source_fields @ cited_fields)

  let decoder =
    let open Decode in
    object_
      (let+ tree = required "tree" slot_decoder
       and+ kind = required "kind" kind_decoder
       and+ file = required "file" path_decoder
       and+ at = required "at" pos_decoder
       and+ after = required "after" pos_decoder
       and+ span = required "span" slice_decoder
       and+ to_ = required "to" content_id_decoder
       and+ target_name = optional "target-name" string
       and+ target_label = optional "target-label" string
       and+ fits = required "fits" boolean
       and+ source_kind = required "source-kind" string
       and+ source_id = optional "source-id" string
       and+ source_parent_id = optional "source-parent-id" content_id_decoder
       and+ cited_kind = required "cited-kind" string
       and+ cited_id = optional "cited-id" string
       and+ cited_item_kind = optional "cited-item-kind" kind_word_decoder
       and+ subject = required "subject" subject_decoder in
       ( tree,
         kind,
         file,
         at,
         after,
         span,
         to_,
         target_name,
         target_label,
         fits,
         source_kind,
         source_id,
         source_parent_id,
         cited_kind,
         cited_id,
         cited_item_kind,
         subject ))
    |> check
         (fun
           ( tree,
             kind,
             file,
             at,
             after,
             span,
             to_,
             target_name,
             target_label,
             fits,
             source_kind,
             source_id,
             source_parent_id,
             cited_kind,
             cited_id,
             cited_item_kind,
             subject )
         ->
           let source_res =
             match (Text.encode source_kind, source_id, source_parent_id) with
             | "declared", Some sid, None -> (
                 match Content_id.of_string (Text.encode sid) with
                 | Some id -> Ok (Declared id)
                 | None -> Error "invalid declared source-id")
             | "example", Some sid, Some parent_id -> (
                 match Content_id.of_string (Text.encode sid) with
                 | Some id -> Ok (Example { id; parent_id })
                 | None -> Error "invalid example source-id")
             | "site", None, None -> Ok Site
             | "test", Some tid, None -> Ok (Test tid)
             | "none", None, None -> Ok No_source
             | _ -> Error "inconsistent source fields"
           in
           let cited_res =
             match (Text.encode cited_kind, cited_id, cited_item_kind) with
             | "declared", Some cid, Some item_kind -> (
                 match Content_id.of_string (Text.encode cid) with
                 | Some id -> Ok (Cited_declared { id; item_kind })
                 | None -> Error "invalid declared cited-id")
             | "external", Some ext, None -> Ok (Cited_external ext)
             | "none", None, None -> Ok No_cited
             | _ -> Error "inconsistent cited fields"
           in
           match (source_res, cited_res) with
           | Error e, _ | _, Error e -> Error e
           | Ok source, Ok cited ->
               validate
                 {
                   tree;
                   kind;
                   file;
                   at;
                   after;
                   span;
                   to_;
                   target_name;
                   target_label;
                   fits;
                   source;
                   cited;
                   subject;
                 })

  let of_json value = Decode.run decoder value
end

module Test = struct
  type t = {
    tree : Slot_name.t;
    test_id : Text.t;
    path : Path.t;
    kind : Code_parse.test_kind;
    at : Lines.position;
    after : Lines.position;
    code : Text.slice;
    name : Code_parse.name_path;
    enclosing_suites : Text.t list;
  }

  let piece_to_json = function
    | Code_parse.Text_piece t -> json_object [ ("text", Json.string t) ]
    | Code_parse.Placeholder t -> json_object [ ("placeholder", Json.string t) ]

  let piece_decoder =
    let open Decode in
    object_
      (let+ text = optional "text" string
       and+ placeholder = optional "placeholder" string in
       (text, placeholder))
    |> check (function
      | Some t, None -> Ok (Code_parse.Text_piece t)
      | None, Some p -> Ok (Code_parse.Placeholder p)
      | _ -> Error "name piece must have exactly one of text or placeholder")

  let kind_to_string = function
    | Code_parse.Test_case -> "test case"
    | Code_parse.Test_suite -> "test suite"

  let kind_decoder =
    Decode.string
    |> Decode.check (fun t ->
        match Text.encode t with
        | "test case" -> Ok Code_parse.Test_case
        | "test suite" -> Ok Code_parse.Test_suite
        | _ -> Error "invalid test kind")

  let validate (r : t) =
    match parse_test_id ~path:r.path r.test_id with
    | None -> Error "test-id must be <path>#<1-based index>"
    | Some test_index ->
        let rec check_suites prev = function
          | [] -> true
          | es :: rest -> (
              match parse_test_id ~path:r.path es with
              | Some k when k > prev && k < test_index -> check_suites k rest
              | _ -> false)
        in
        if not (valid_pos_pair r.at r.after) then
          Error "at and after positions are invalid or inverted"
        else if not (valid_slice r.code) then Error "invalid code slice"
        else if r.name = [] then Error "test name path must not be empty"
        else if not (check_suites 0 r.enclosing_suites) then
          Error
            "enclosing-suites must hold strictly increasing earlier test IDs \
             of path"
        else Ok r

  let of_tree ~tree analysis =
    List.map
      (fun (t : Tree.test) ->
        {
          tree;
          test_id = t.test_id;
          path = t.file;
          kind = t.kind;
          at = t.at;
          after = t.after;
          code = t.code;
          name = t.name;
          enclosing_suites = t.enclosing_suite_ids;
        })
      (Tree.tests analysis)

  let to_json r =
    match validate r with
    | Error msg -> invalid_arg ("Stream_records.Test.to_json: " ^ msg)
    | Ok r ->
        let name_json =
          Json.array
            (List.map
               (fun own -> Json.array (List.map piece_to_json own))
               r.name)
        in
        json_object
          [
            ("tree", Json.string (Slot_name.to_text r.tree));
            ("test-id", Json.string r.test_id);
            ("path", Json.string (Path.to_text r.path));
            ("kind", json_string (kind_to_string r.kind));
            ("at", pos_to_json r.at);
            ("after", pos_to_json r.after);
            ("code", slice_to_json r.code);
            ("name", name_json);
            ( "enclosing-suites",
              Json.array (List.map Json.string r.enclosing_suites) );
          ]

  let decoder =
    let open Decode in
    object_
      (let+ tree = required "tree" slot_decoder
       and+ test_id = required "test-id" string
       and+ path = required "path" path_decoder
       and+ kind = required "kind" kind_decoder
       and+ at = required "at" pos_decoder
       and+ after = required "after" pos_decoder
       and+ code = required "code" slice_decoder
       and+ name = required "name" (array (array piece_decoder))
       and+ enclosing_suites = required "enclosing-suites" (array string) in
       { tree; test_id; path; kind; at; after; code; name; enclosing_suites })
    |> check validate

  let of_json value = Decode.run decoder value
end

module Ack = struct
  type t = {
    tree : Slot_name.t;
    file : Path.t;
    at : Lines.position;
    after : Lines.position;
    span : Text.slice;
    finding_class : Class_slug.t;
    subject : Subject.t;
    hash_prefix : Text.t;
  }

  let validate (r : t) =
    if not (valid_pos_pair r.at r.after) then
      Error "at and after positions are invalid or inverted"
    else if not (valid_slice r.span) then Error "invalid span"
    else if not (is_hash_prefix (Text.encode r.hash_prefix)) then
      Error "invalid hash-prefix"
    else Ok r

  let of_tree ~tree analysis =
    List.map
      (fun (a : Tree.ack) ->
        {
          tree;
          file = a.file;
          at = a.at;
          after = a.after;
          span = a.span;
          finding_class = a.finding_class;
          subject = a.subject;
          hash_prefix = a.hash_prefix;
        })
      (Tree.acks analysis)

  let to_json r =
    match validate r with
    | Error msg -> invalid_arg ("Stream_records.Ack.to_json: " ^ msg)
    | Ok r ->
        json_object
          [
            ("tree", Json.string (Slot_name.to_text r.tree));
            ("file", Json.string (Path.to_text r.file));
            ("at", pos_to_json r.at);
            ("after", pos_to_json r.after);
            ("span", slice_to_json r.span);
            ("finding-class", Json.string (Class_slug.to_text r.finding_class));
            ("subject", Json.string (Subject.to_text r.subject));
            ("hash-prefix", Json.string r.hash_prefix);
          ]

  let decoder =
    let open Decode in
    object_
      (let+ tree = required "tree" slot_decoder
       and+ file = required "file" path_decoder
       and+ at = required "at" pos_decoder
       and+ after = required "after" pos_decoder
       and+ span = required "span" slice_decoder
       and+ finding_class = required "finding-class" class_slug_decoder
       and+ subject = required "subject" subject_decoder
       and+ hash_prefix = required "hash-prefix" string in
       { tree; file; at; after; span; finding_class; subject; hash_prefix })
    |> check validate

  let of_json value = Decode.run decoder value
end
