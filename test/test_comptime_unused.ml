open Sexplib0.Sexp_conv

[%%global_debug_log_level 5]

let _get_local_debug_runtime =
  let rt = Minidebug_db.debug_db_file ~log_level:7 "comptime_unused" in
  fun () -> rt

let%track6_sexp f (x : int) : int =
  let y : int = x + 1 in
  y * 2

(* Forcing a lazy pattern must still happen inside the binding's scope. *)
module Runtime = (val _get_local_debug_runtime ())

let () = Runtime.max_nesting_depth := Some 0
let%track6_sexp (lazy (forced_inside : bool)) = lazy (Runtime.exceeds_max_nesting ())
let () = assert (forced_inside && not (Runtime.exceeds_max_nesting ()))

[%%global_debug_interrupts { max_nesting_depth = 20; max_num_children = 50 }]

let%track7_sexp pair : int * int = (f 3, 2)

let%track7_sexp sum : int option -> int = function
  | None -> 0
  | Some n ->
      let (a, b) : int * int = pair in
      match (n + a : int) with
      | m ->
          for i = 1 to b do
            assert (i <= b)
          done;
          [%log7_entry "sum"; m + b]

(* Explicit logs keep these scopes even though implicit result logs are absent. *)
let%debug6_sexp total : int =
  [%log5 "sum"];
  sum (Some 1)

(* At the cutoff, only %diagn suppresses the implicit result log. *)
let%diagn5_sexp answer : int =
  [%log5 "total"];
  total

let () = assert (answer = 11)
