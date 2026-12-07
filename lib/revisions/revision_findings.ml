(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_findings
open Sinter_ontology
module Records = Sinter_documents.Stream_records
module Declared_item = Records.Declared_item
module Edge_record = Records.Edge
module Text_map = Map.Make (Text)
module Subject_map = Map.Make (Subject)

type finding_class = Needs_revision | Suspect

type location = {
  path : Sinter_paths.Path.t;
  span : Text.slice;
  at : Lines.position;
  after : Lines.position;
}

type t = {
  class_ : finding_class;
  subject : Subject.t;
  location : location option;
}

let text s =
  match Text.decode s with
  | Ok t -> t
  | Error _ -> invalid_arg "Revision_findings.text: not UTF-8"

let class_word = function
  | Needs_revision -> "needs-revision"
  | Suspect -> "suspect"

let class_slug c =
  match Class_slug.of_text (text (class_word c)) with
  | Some slug -> slug
  | None -> invalid_arg "Revision_findings.class_slug: not a class slug"

let compare_location a b =
  let c = Sinter_paths.Path.compare a.path b.path in
  if c <> 0 then c
  else
    let c = Int.compare a.span.from b.span.from in
    if c <> 0 then c else Int.compare a.span.to_ b.span.to_

module Location_set = Set.Make (struct
  type t = location

  let compare = compare_location
end)

let compare a b =
  let c = String.compare (class_word a.class_) (class_word b.class_) in
  if c <> 0 then c
  else
    let c = Subject.compare a.subject b.subject in
    if c <> 0 then c else Option.compare compare_location a.location b.location

let label (item : Declared_item.t) =
  match Object.view item.object_ with
  | Object.Declared_item { label; _ } -> label
  | Object.Example _ | Object.Name _ | Object.Pin _ | Object.Ext _
  | Object.Approval _ | Object.Decline _ | Object.Void _ | Object.Extension _ ->
      None

let by_name items =
  List.fold_left
    (fun map (item : Declared_item.t) ->
      Text_map.add_to_list item.name item map)
    Text_map.empty items

let unique map name =
  match Text_map.find_opt name map with Some [ item ] -> Some item | _ -> None

let unique_owners items =
  List.fold_left
    (fun map (item : Declared_item.t) ->
      if item.slug_owner then
        Text_map.update item.name
          (function None -> Some true | Some _ -> Some false)
          map
      else map)
    Text_map.empty items

let one_owner owners name =
  match Text_map.find_opt name owners with
  | Some unique -> unique
  | None -> false

let declaration_location (item : Declared_item.t) =
  {
    path = item.file;
    span = item.declaration_span;
    at = item.at;
    after = item.after;
  }

let subject_of_name name =
  match Subject.of_text name with
  | Ok subject -> subject
  | Error _ -> invalid_arg "Revision_findings: an item name is not a subject"

let same_label a b =
  match (a, b) with Some x, Some y -> Text.equal x y | _ -> false

(* @satisfies revisions#give-needs-revision-findings@r1
   Each declared item of the tree whose base item has the same current
   revision gives one finding when the kinds or the content hashes of the two
   items differ, with the item name as subject and the declaration span as
   location. *)
let needs_revision ~tree ~base =
  let tree_names = by_name tree and base_names = by_name base in
  let tree_owners = unique_owners tree and base_owners = unique_owners base in
  let corresponds = function
    | Name_set.Shared -> true
    | Name_set.Owned name ->
        one_owner tree_owners name && one_owner base_owners name
  in
  let finding (d : Declared_item.t) =
    match Name_set.of_item d with
    | Some set when corresponds set -> (
        match (unique tree_names d.name, unique base_names d.name) with
        | Some _, Some e
          when Option.equal Name_set.equal (Name_set.of_item e) (Some set)
               && same_label (label d) (label e)
               && ((not (d.kind = e.kind))
                  || not
                       (String.equal
                          (d.content_hash :> string)
                          (e.content_hash :> string))) ->
            Some
              {
                class_ = Needs_revision;
                subject = subject_of_name d.name;
                location = Some (declaration_location d);
              }
        | _ -> None)
    | Some _ | None -> None
  in
  List.sort_uniq compare (List.filter_map finding tree)

let is_pin id = String.equal (Content_id.kind_word id) "pin"

let current names name =
  match Text_map.find_opt name names with
  | None | Some [] -> Citation.No_item
  | Some [ item ] -> Citation.Current (label item)
  | Some (_ :: _ :: _) -> Citation.Duplicates

let has_source (e : Edge_record.t) =
  match e.source with
  | Edge_record.Declared _ | Edge_record.Example _ | Edge_record.Site
  | Edge_record.Test _ ->
      true
  | Edge_record.No_source -> false

(* @satisfies revisions#give-suspect-findings@r1
   Each distinct subject of the pinned citation edges from a declared item, an
   example object, a site, or a test that are suspect in the tree gives one
   finding, located at its citation only when one citation has that subject. *)
let suspect ~items ~edges =
  let names = by_name items in
  let counts (e : Edge_record.t) =
    is_pin e.to_ && has_source e
    &&
    match (e.target_name, e.target_label) with
    | Some name, Some label -> Citation.suspect ~label (current names name)
    | _ -> false
  in
  let groups =
    List.fold_left
      (fun map (e : Edge_record.t) ->
        if counts e then
          let location =
            { path = e.file; span = e.span; at = e.at; after = e.after }
          in
          Subject_map.update e.subject
            (fun set ->
              Some
                (Location_set.add location
                   (Option.value set ~default:Location_set.empty)))
            map
        else map)
      Subject_map.empty edges
  in
  Subject_map.fold
    (fun subject locations acc ->
      let location =
        if Location_set.cardinal locations = 1 then
          Location_set.min_elt_opt locations
        else None
      in
      { class_ = Suspect; subject; location } :: acc)
    groups []
  |> List.sort compare

let slot =
  match Slot_name.of_text (text "head") with
  | Some slot -> slot
  | None -> invalid_arg "Revision_findings.slot: not a slot name"

let of_trees ~tree ~base =
  let items = Declared_item.of_tree ~tree:slot tree in
  let revisions =
    match base with
    | Some base ->
        needs_revision ~tree:items ~base:(Declared_item.of_tree ~tree:slot base)
    | None -> []
  in
  List.merge compare revisions
    (suspect ~items ~edges:(Edge_record.of_tree ~tree:slot tree))

let message words =
  match Message.of_text (text words) with
  | Ok message -> message
  | Error _ -> invalid_arg "Revision_findings.message: not a message"

let message_of = function
  | Needs_revision ->
      message
        "The item changed since the base tree, and its revision label stayed \
         the same."
  | Suspect ->
      message
        "The citation pins a revision that is not the current revision of the \
         cited item."

let to_finding_parts ~tree f =
  let location =
    Option.map
      (fun l ->
        match Location.of_positions l.path ~start:l.at ~after:l.after with
        | Ok location -> location
        | Error _ ->
            invalid_arg "Revision_findings.to_finding_parts: invalid positions")
      f.location
  in
  match
    Finding_parts.make ~tree:(Some tree) ~class_slug:(class_slug f.class_)
      ~subject:f.subject ~message:(message_of f.class_) ~location ~mark:None
      ~related:[] ~ackable:false
  with
  | Ok parts -> parts
  | Error _ -> invalid_arg "Revision_findings.to_finding_parts: invalid parts"
