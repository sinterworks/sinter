(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let tests =
  [
    Alcotest.test_case "names each mode" `Quick (fun () ->
        Alcotest.(check (list string))
          "the names" [ "tree"; "diff" ]
          (List.map Sinter_core.Mode.name
             [ Sinter_core.Mode.Tree; Sinter_core.Mode.Diff ]));
  ]
