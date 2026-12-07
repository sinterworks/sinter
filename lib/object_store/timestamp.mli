(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The form of the member [ts] of a statement that a program writes, as
    [object-store#write-only-accepted-records@r1] narrows the [date-time] rule
    of RFC 3339. *)

val is_valid : string -> bool
(** [is_valid bytes] is [true] when [bytes] is [YYYY-MM-DDTHH:MM:SSZ] with
    decimal digits, an uppercase [T], and an uppercase [Z], such as
    ["2026-10-31T14:05:09Z"], where the month is from 01 to 12, the day is from
    01 to the number of days of that month in that year of the Gregorian
    calendar (29 in February of a leap year), the hour is from 00 to 23, the
    minute is from 00 to 59, and the second is from 00 to 59. It is [false] for
    every other byte sequence, such as one with a fraction of a second, a
    numeric offset, a lowercase [t] or [z], or the leap second [60]. *)
