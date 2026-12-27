open Minidebug_client
module Db = Tui_db
module I = Interactive

let viewer = Sys.argv.(1)

let check_contains text expected =
  if not (Re.execp (Re.compile (Re.str expected)) text) then
    failwith (Printf.sprintf "Expected %S in %S" expected text)

let cli db_path args exit_code =
  let argv = Array.of_list (viewer :: db_path :: args) in
  let ((out_ch, _, err_ch) as proc) =
    Unix.open_process_args_full viewer argv (Unix.environment ())
  in
  let out = In_channel.input_all out_ch in
  let err = In_channel.input_all err_ch in
  if Unix.close_process_full proc <> Unix.WEXITED exit_code then
    failwith (Printf.sprintf "Unexpected exit for %s: %s%s" (String.concat " " args) out err);
  (out, err)

let check_read_only db_path =
  if not Sys.win32 then (
    Unix.chmod db_path 0o444;
    Fun.protect ~finally:(fun () -> Unix.chmod db_path 0o600) (fun () ->
        match Unix.access db_path [ Unix.W_OK ] with
        | () -> print_endline "Skipping chmod checks (still writable)"
        | exception Unix.Unix_error (Unix.EACCES, _, _) ->
            List.iter
              (fun args ->
                let _, err = cli db_path args 1 in
                check_contains err "must be writable";
                if Re.execp (Re.compile (Re.str "Sqlite3.")) err then failwith err)
              [ [ "tui"; "--db-mode" ]; [ "tui-status" ]; [ "tui-render" ];
                [ "tui-cmd"; "down" ] ]))

let () =
  let db_path = Filename.temp_file "tui test " ".db" in
  let trace = In_channel.with_open_bin Sys.argv.(2) In_channel.input_all in
  Out_channel.with_open_bin db_path (fun ch -> output_string ch trace);
  check_read_only db_path;
  let readers expected =
    List.iter
      (fun command -> check_contains (fst (cli db_path [ command ] 0)) expected)
      [ "tui-status"; "tui-render" ]
  in
  readers ("Start TUI server first: minidebug_view " ^ Filename.quote db_path);
  let server = Db.create db_path in
  Db.ensure_tables server;
  let client = Db.create db_path in
  let sql statement = Sqlite3.exec client.db statement |> Sqlite3.Rc.check in
  let enqueue batch_id command =
    match Db.insert_command client ~client_id:"test" ~batch_id command with
    | Ok _ -> ()
    | Error e -> failwith e
  in
  enqueue "withdraw" "q";
  let timeout = Db.wait_for_batch client "withdraw" ~timeout_sec:0.01 in
  check_contains (Result.get_error timeout) "no TUI state yet";
  check_contains (Result.get_error timeout) "1 unprocessed command(s) withdrawn";
  let module Q = Query.Make (struct let db_path = db_path end) in
  let initial_state = I.initial_state (module Q) in
  let run initial_state command_stream =
    I.run_with_db (module Q) ~initial_state ~command_stream
      ~db_callbacks:(Db.make_db_callbacks server)
      ~persist_final:(Db.persist_state_atomic ~stopped:true server)
      ~render_screen:(fun _ ~width:_ ~height:_ -> ())
      ~output_size:(fun () -> (80, 24)) ~finalize:ignore
  in
  (* Control the background completion without racing a real search domain. *)
  let completed_ref = ref false in
  let slot =
    I.{ search_type = RegularSearch "absent"; domain_handle = None;
        completed_ref; results = Hashtbl.create 1 }
  in
  let counts = Hashtbl.create 1 in
  Hashtbl.add counts I.SlotNumber.S1 0;
  let searching =
    { initial_state with
      search_slots = I.SlotMap.singleton S1 slot; search_result_counts = counts }
  in
  let revision () = Db.read_revision client in
  let check_revision expected =
    if revision () <> expected then failwith "Unexpected state revision"
  in
  let status expected = check_contains (fst (cli db_path [ "tui-status" ] 0)) expected in
  let steps = Queue.create () in
  let step f = Queue.add f steps in
  step (fun () ->
      readers "TUI: running";
      check_revision 1;
      status "0 results (searching...)";
      completed_ref := true);
  step (fun () ->
      status "0 results (done)";
      check_revision 2;
      sql "UPDATE tui_heartbeat SET last_seen = 1";
      readers "no heartbeat since 1970-01-01 00:00:01 UTC";
      Unix.sleepf 1.1);
  step (fun () ->
      readers "TUI: running";
      check_revision 2;
      enqueue "mixed" "frobnicate";
      enqueue "mixed" "t");
  step (fun () ->
      let result = Db.wait_for_batch client "mixed" ~timeout_sec:1. in
      check_contains (Result.get_error result) "Unknown command: frobnicate";
      status "Times: OFF";
      check_revision 3;
      enqueue "quit" "q");
  run searching (fun _ -> Queue.take steps (); None);
  if not (Queue.is_empty steps) then failwith "Premature quit";
  Db.wait_for_batch client "quit" ~timeout_sec:1. |> Result.get_ok;
  readers "TUI: stopped";
  check_revision 4;

  (* An extract search can replace its only highlight during a keypress.
     The first root is always visible, the target is inside an ellipsis. *)
  let roots = Q.get_root_entries ~with_values:false in
  let key (entry : Query.entry) = (entry.scope_id, entry.seq_id) in
  let first = key (List.hd roots) in
  let target = List.find (fun e -> e.Query.message = "target_entry") roots |> key in
  let render () = fst (cli db_path [ "tui-render" ] 0) in
  completed_ref := false;
  Hashtbl.replace counts S1 1;
  Hashtbl.add slot.results first true;
  run searching (fun _ ->
      if !completed_ref then (
        status "1 results (done)";
        check_contains (render ()) "target_entry";
        Some I.Quit)
      else (
        if Re.execp (Re.compile (Re.str "target_entry")) (render ()) then
          failwith "Target already visible before the highlight moved";
        Hashtbl.remove slot.results first;
        Hashtbl.add slot.results target true;
        completed_ref := true;
        Some (I.Navigate `Down)));

  (* A locked writer must not make an idle poll wait out the five-second
     busy timeout used for snapshot and command writes. *)
  let callbacks = Db.make_db_callbacks server in
  sql "BEGIN IMMEDIATE";
  let start = Unix.gettimeofday () in
  ignore (callbacks.poll_commands ());
  let elapsed = Unix.gettimeofday () -. start in
  sql "ROLLBACK";
  if elapsed >= 4. then failwith "Idle heartbeat blocked on writer";

  (* A failed loop leaves its last beat to expire. *)
  let exception Interrupted in
  (try run initial_state (fun _ -> raise Interrupted) with Interrupted -> ());
  readers "TUI: running";
  sql "UPDATE tui_heartbeat SET last_seen = strftime('%s','now') + 3600";
  readers "heartbeat in the future";
  sql "UPDATE tui_heartbeat SET last_seen = 1";
  readers "no heartbeat since";
  run initial_state (fun _ -> Some I.Quit);
  readers "TUI: stopped";

  (* A 3.2.0 writer updates only tui_state. Also try opening a pre-heartbeat DB. *)
  sql "UPDATE tui_state SET revision = revision + 1";
  readers "unknown (no heartbeat for this revision)";
  sql "DROP TABLE tui_heartbeat";
  readers "unknown (no heartbeat for this revision)";
  Db.close client;
  Db.close server;
  check_read_only db_path
