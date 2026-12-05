(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = { descriptor : Graph_descriptor.t; nodes : Node.t list }

let ( let* ) = Result.bind
let invalid detail = Error (Run_fault.Invalid_input { what = "graph"; detail })

let error_text = function
  | Graph_descriptor.Malformed detail -> detail
  | Duplicate_node n -> "two nodes have the name " ^ Node_name.to_string n
  | Invalid_output { node; stream } ->
      Printf.sprintf "the node %s cannot write the stream %s"
        (Node_name.to_string node)
        (Stream_name.to_string stream)
  | Sink_input { node; stream } ->
      Printf.sprintf "the node %s cannot read the sink %s"
        (Node_name.to_string node)
        (Stream_name.to_string stream)
  | Uncovered_input { node; stream } ->
      Printf.sprintf "no source and no node writes %s, which the node %s needs"
        (Stream_name.to_string stream)
        (Node_name.to_string node)
  | Extension_output { node; stream } ->
      Printf.sprintf "the extension node %s cannot write the stream %s"
        (Node_name.to_string node)
        (Stream_name.to_string stream)
  | Cycle n -> "the node " ^ Node_name.to_string n ^ " lies on a cycle"

let fits descriptor node =
  let d = Node.descriptor node in
  let kind s = Graph_descriptor.kind_of descriptor s in
  let inputs =
    Node_descriptor.required_inputs d @ Node_descriptor.optional_inputs d
  in
  let reads_intents s = kind s = Some Stream_kind.Read_intent in
  match (node, Node_descriptor.role d) with
  | Transform _, Transform -> true
  | Discovery _, Host_reader -> not (List.exists reads_intents inputs)
  | Byte_reader _, Host_reader -> (
      inputs <> []
      && List.for_all reads_intents inputs
      &&
      match Node_descriptor.outputs d with
      | [ out ] -> kind out = Some Stream_kind.File_content
      | _ -> false)
  | (Transform _ | Discovery _ | Byte_reader _), _ -> false

let make ~streams ~sources nodes =
  let* descriptor =
    Result.map_error
      (fun e ->
        Run_fault.Invalid_input { what = "graph"; detail = error_text e })
      (Graph_descriptor.make ~streams ~sources
         ~nodes:(List.map Node.descriptor nodes))
  in
  match List.find_opt (fun n -> not (fits descriptor n)) nodes with
  | Some n ->
      invalid
        ("the node "
        ^ Node_name.to_string (Node_descriptor.name (Node.descriptor n))
        ^ " does not fit the shape of its role")
  | None ->
      let by_name =
        List.map (fun n -> (Node_descriptor.name (Node.descriptor n), n)) nodes
      in
      Ok
        {
          descriptor;
          nodes =
            List.filter_map
              (fun d ->
                List.find_map
                  (fun (name, n) ->
                    if Node_name.equal name (Node_descriptor.name d) then Some n
                    else None)
                  by_name)
              (Graph_descriptor.nodes descriptor);
        }

let descriptor g = g.descriptor
let nodes g = g.nodes
