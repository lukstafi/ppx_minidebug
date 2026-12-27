module I = Minidebug_client.Interactive
module Tui = Minidebug_tui.Tui

(* Construct the keys directly because the two Notty versions decode CR differently. *)
let ctrl_m = (`ASCII 'M', [ `Ctrl ])

let prompt_keys : (string * Notty.Unescape.key * I.command option) list =
  [
    ("Enter", (`Enter, []), Some InputEnter);
    ("Ctrl+M", ctrl_m, Some InputEnter);
    ("Escape", (`Escape, []), Some InputEscape);
    ("Backspace", (`Backspace, []), Some InputBackspace);
  ]

let check mode parse cases =
  List.iter
    (fun (name, key, expected) ->
      if parse key <> expected then failwith (Printf.sprintf "%s / %s" mode name))
    cases

let () =
  let text_prompt_keys =
    prompt_keys @ [ ("M", (`ASCII 'M', []), Some (I.InputChar 'M')) ]
  in
  check "search" (fun key -> Tui.parse_key ~search_input:"foo" key) text_prompt_keys;
  check "quiet path"
    (fun key -> Tui.parse_key ~quiet_path_input:"foo" key)
    text_prompt_keys;
  check "scope ID"
    (fun key -> Tui.parse_key ~goto_input:"12" key)
    (prompt_keys
    @ [ ("3", (`ASCII '3', []), Some (I.InputChar '3')); ("M", (`ASCII 'M', []), None) ]);
  check "navigation"
    (fun key -> Tui.parse_key key)
    [
      ("Enter", (`Enter, []), Some I.ToggleExpansion);
      ("Ctrl+M", ctrl_m, Some I.ToggleExpansion);
      ("Escape", (`Escape, []), Some I.Quit);
      ("Backspace", (`Backspace, []), None);
      ("M", (`ASCII 'M', []), Some I.GotoPrevHighlight);
    ]
