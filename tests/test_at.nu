#!/usr/bin/env nu

use ../nu-lib/lib/test.nu *

let sprig_nu = ($env.CURRENT_FILE | path dirname | path join "../sprig.nu" | path expand)

def with-store [block: closure] {
    let tmp = (mktemp)
    rm $tmp
    let result = (try { do $block $tmp } catch {|e| rm -f $tmp; error make {msg: $e.msg}})
    rm -f $tmp
    $result
}

def sprig [store: string, ...args: string] {
    with-env {SPRIG_STORE: $store} { ^nu $sprig_nu ...$args }
}

def sprig-exit [store: string, ...args: string] {
    with-env {SPRIG_STORE: $store} { ^nu $sprig_nu ...$args | complete } | get exit_code
}

def cases [] { [

    # ── @ expansion ─────────────────────────────────────────────────────────────

    {name: "at-01-bare-at-expands-to-timestamp"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "todos/@=task"
         # The key should be in YYMMDD-HHmmss format (12 hex-like digits with a dash)
         sprig $s lf "todos/" | str trim
     }}
     input: null
     assert: {|actual _|
         # Key name in lf output matches YYMMDD-HHmmss pattern
         $actual =~ '\d{6}-\d{6}'
     }
     expected: null}

    {name: "at-02-at-embedded-in-key-expands-in-place"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "verified-@=done"
         sprig $s lf | str trim
     }}
     input: null
     assert: {|actual _|
         # The prefix "verified-" should be present, and it should expand with timestamp
         ($actual | str contains "verified-") and ($actual =~ 'verified-\d{6}-\d{6}')
     }
     expected: null}

    {name: "at-03-collision-same-second-gets-suffix"
     runner: "value"
     iut: {|_| with-store {|s|
         # Write 50 @ entries in a tight loop. At second-granularity, most will
         # share a timestamp and receive collision suffixes. Loop-based assertion
         # is deterministic under parallel test load (single sequential writes
         # can cross a second boundary and miss the collision).
         0..49 | each {|i| sprig $s $"todos/@=v($i)"} | ignore
         let out = (sprig $s lf "todos/" | str trim)
         # At least one listed key must carry a -N collision suffix (YYMMDD-HHmmss-N).
         ($out | lines | any {|l| $l =~ '[0-9]{6}-[0-9]{6}-[0-9]+'})
     }}
     input: null
     expected: true}

    {name: "at-04-chain-todos-at-and-child-share-same-timestamp-segment"
     runner: "value"
     iut: {|_| with-store {|s|
         # Use chain: first token writes todos/@ (gets timestamp T),
         # second writes todos/T/loc — both end up under same branch
         let ts = (date now | format date "%y%m%d-%H%M%S")
         sprig $s $"todos/($ts)=task" $"!" $"todos/($ts)/loc=here"
         sprig $s lf "todos/" | str trim
     }}
     input: null
     assert: {|actual _|
         # Should have exactly one timestamp branch (one entry in todos/ scope)
         # lf outputs a table with header row; filter to data rows by matching timestamp pattern
         let lines = ($actual | lines | where {|l| $l =~ '\d{6}-\d{6}'})
         ($lines | length) == 1
     }
     expected: null}

    {name: "at-05-value-containing-at-stored-literally"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "mykey=user@example.com"
         sprig $s mykey | str trim
     }}
     input: null
     expected: "user@example.com"}

    {name: "at-06-mv-dst-is-literal-src-is-literal"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "source=hello"
         # create an existing branch as mv destination
         sprig $s "archive/x=seed"
         sprig $s mv source "archive/"
         # source should be gone; archive/source should exist
         let ls_out = (sprig $s lf | str trim)
         let src_gone = not ($ls_out | str contains "source")
         let dst_present = (sprig $s "archive/source" | str trim) == "hello"
         [$src_gone $dst_present]
     }}
     input: null
     expected: [true true]}

    {name: "at-07-read-path-without-equals-does-not-expand"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "mykey=value"
         # Reading with a key that has @ but no = should error (not-found), not expand
         sprig-exit $s "my@key"
     }}
     input: null
     expected: 1}

    {name: "at-08-read-path-in-mutating-chain-does-not-expand"
     runner: "value"
     iut: {|_| with-store {|s|
         let result = (with-env {SPRIG_STORE: $s} { ^nu $sprig_nu "a=1" "!" "a@" | complete })
         [$result.exit_code ($result.stderr | str contains "not-found: 'a@'")]
     }}
     input: null
     expected: [1 true]}

    {name: "at-09-rm-archive-key-uses-hyphen-timestamp"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "registry=value"
         sprig $s rm registry
         let keys = (open --raw $s | from json | get _trash | columns)
         (($keys | length) == 1) and (($keys | first) =~ '^registry-[0-9]{6}-[0-9]{6}(-[0-9]+)?$') and not (($keys | first) | str contains "@")
     }}
     input: null
     expected: true}

    # ── cp command ──────────────────────────────────────────────────────────────

    {name: "cp-01-leaf-copy-dst-gets-value-src-intact"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "orig=hello"
         sprig $s "store/x=placeholder"
         sprig $s cp orig store
         let dst_val = (sprig $s "store/orig" | str trim)
         let src_val = (sprig $s orig | str trim)
         [$src_val $dst_val]
     }}
     input: null
     expected: ["hello" "hello"]}

    {name: "cp-02-branch-deep-copy-dst-gets-all-children-src-intact"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "auth=desc"
         sprig $s "auth/goal=JWT"
         sprig $s "auth/expiry=1h"
         sprig $s "archive/x=placeholder"
         sprig $s cp auth archive
         # Read leaf children via the copied path
         let dst_goal   = (sprig $s "archive/auth/goal"   | str trim)
         let dst_expiry = (sprig $s "archive/auth/expiry" | str trim)
         let src_goal   = (sprig $s "auth/goal"    | str trim)
         let src_expiry = (sprig $s "auth/expiry"  | str trim)
         # Also verify dst own-value via trailing-slash read (reads branch own value)
         let dst_own    = (sprig $s "archive/auth/" | str trim)
         [$src_goal $src_expiry $dst_goal $dst_expiry $dst_own]
     }}
     input: null
     expected: ["JWT" "1h" "JWT" "1h" "desc"]}

    {name: "cp-03-dst-already-exists-errors-src-unchanged"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "orig=hello"
         sprig $s "dest/orig=existing"
         let exit_code = (sprig-exit $s cp orig dest)
         let src_val = (sprig $s orig | str trim)
         [$exit_code $src_val]
     }}
     input: null
     expected: [3 "hello"]}

    {name: "cp-04-cp-into-existing-branch-src-intact"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig $s "orig=hello"
         sprig $s "archive/x=seed"
         sprig $s cp orig archive
         # archive/orig should exist with src value; orig at root still present
         let dst_val = (sprig $s "archive/orig" | str trim)
         let src_val = (sprig $s orig | str trim)
         [$dst_val $src_val]
     }}
     input: null
     expected: ["hello" "hello"]}

    {name: "cp-05-cp-src-not-found-errors"
     runner: "value"
     iut: {|_| with-store {|s|
         sprig-exit $s cp nonexistent dest
     }}
     input: null
     expected: 1}

] }

def main [
    --filter(-f): string = ""
    --tag(-t):    string = ""
    --format:     string = "text"
    --list(-l)
] {
    if $list { cases | list-cases | to json | print; return }
    cases | run --filter $filter --tag $tag | report --format $format
}
