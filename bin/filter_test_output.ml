(** Filter to remove non-deterministic lines from test output. Reads from stdin, writes to
    stdout. *)

(** Replace time spans like <123.45μs> or <1.23ms> with <TIME> *)
let filter_time_spans line =
  let re = Str.regexp "<[0-9.]+\\(μs\\|ms\\|s\\)>" in
  Str.global_replace re "<TIME>" line

(** Replace standalone time spans like 123.45μs or 1.23ms or 123ns with TIME (used in
    profile command output where times are not angle-bracketed). Matches μs, ms, ns
    suffixes and also fractional seconds like 1.23s. *)
let filter_bare_time_spans line =
  (* First handle μs, ms, ns (safe - no false positives) *)
  let re1 = Str.regexp "[0-9.]+\\(μs\\|ms\\|ns\\)" in
  let line = Str.global_replace re1 "TIME" line in
  (* Then handle fractional seconds like 1.23s (requires decimal point) *)
  let re2 = Str.regexp "[0-9]+\\.[0-9]+s" in
  Str.global_replace re2 "TIME" line

(** The run header's command line names the test executable the way dune invoked it, which
    on Windows is [.\test.exe] where every other platform has [./test.exe]. *)
let filter_command_line line =
  let prefix = "Command: .\\" in
  let n = String.length prefix in
  if String.length line >= n && String.sub line 0 n = prefix then
    "Command: ./" ^ String.sub line n (String.length line - n)
  else line

(** With [--profile-table], the lines after a row of dashes are the rows of the profile
    command's table. Their columns are padded by the printed width of each time and they
    are ordered by measured time, both of which vary between runs: the padding after a
    time is made uniform and the rows are sorted before printing. *)
let () =
  let profile_table = Array.exists (String.equal "--profile-table") Sys.argv in
  let table_rows = ref [] in
  let in_table = ref false in
  let is_rule line = String.length line > 0 && String.for_all (Char.equal '-') line in
  let uniform_padding = Str.global_replace (Str.regexp "TIME  +") "TIME     " in
  (try
     while true do
       let line = input_line stdin in
       (* Skip lines that start with "Timestamp:" or "Elapsed:" *)
       let is_timestamp =
         String.length line >= 11 && String.sub line 0 11 = "Timestamp: "
       in
       let is_elapsed = String.length line >= 9 && String.sub line 0 9 = "Elapsed: " in
       if (not is_timestamp) && not is_elapsed then
         let line =
           filter_command_line (filter_bare_time_spans (filter_time_spans line))
         in
         if !in_table then table_rows := uniform_padding line :: !table_rows
         else (
           print_endline line;
           if profile_table && is_rule line then in_table := true)
     done
   with End_of_file -> ());
  List.iter print_endline (List.sort String.compare !table_rows)
