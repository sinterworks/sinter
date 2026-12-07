(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let digit s i = s.[i] >= '0' && s.[i] <= '9'
let value s i = Char.code s.[i] - Char.code '0'

let number s from count =
  let rec go i acc =
    if i >= from + count then Some acc
    else if digit s i then go (i + 1) ((acc * 10) + value s i)
    else None
  in
  go from 0

let leap year = year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0)

let days_in ~year ~month =
  match month with
  | 2 -> if leap year then 29 else 28
  | 4 | 6 | 9 | 11 -> 30
  | _ -> 31

(* @satisfies object-store#write-only-accepted-records@r1
   A `ts` is `YYYY-MM-DDTHH:MM:SSZ` with an uppercase `T` and `Z`, no
   fraction of a second, a day that exists in its month and year, and
   seconds from `00` to `59`. *)
let is_valid s =
  String.length s = 20
  && s.[4] = '-'
  && s.[7] = '-'
  && s.[10] = 'T'
  && s.[13] = ':'
  && s.[16] = ':'
  && s.[19] = 'Z'
  &&
  match
    ( number s 0 4,
      number s 5 2,
      number s 8 2,
      number s 11 2,
      number s 14 2,
      number s 17 2 )
  with
  | Some year, Some month, Some day, Some hour, Some minute, Some second ->
      month >= 1 && month <= 12 && day >= 1
      && day <= days_in ~year ~month
      && hour <= 23 && minute <= 59 && second <= 59
  | _ -> false
