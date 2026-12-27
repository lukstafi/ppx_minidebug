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
    ("M", (`ASCII 'M', []), Some (InputChar 'M'));
    ("3", (`ASCII '3', []), Some (InputChar '3'));
  ]

let check_mode mode ~goto_input ~quiet_path_input ~search_input cases =
  let in_prompt = Tui.prompt_active ~goto_input ~quiet_path_input ~search_input in
  List.iter
    (fun (name, key, expected) ->
      if Tui.parse_key ~in_prompt key <> expected then
        failwith (Printf.sprintf "%s / %s" mode name))
    cases

let () =
  check_mode "search" ~goto_input:None ~quiet_path_input:None ~search_input:(Some "foo")
    prompt_keys;
  check_mode "quiet path" ~goto_input:None ~quiet_path_input:(Some "foo")
    ~search_input:None prompt_keys;
  check_mode "scope ID" ~goto_input:(Some "12") ~quiet_path_input:None ~search_input:None
    prompt_keys;
  check_mode "navigation" ~goto_input:None ~quiet_path_input:None ~search_input:None
    [
      ("Enter", (`Enter, []), Some I.ToggleExpansion);
      ("Ctrl+M", ctrl_m, Some I.ToggleExpansion);
      ("Escape", (`Escape, []), Some I.Quit);
      ("Backspace", (`Backspace, []), None);
      ("M", (`ASCII 'M', []), Some I.GotoPrevHighlight);
    ]
