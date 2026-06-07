#!/usr/bin/env nu
# cat_helper.nu — pure cat helper for test_sprig_cat.nu
# Called from nu_src strings in the test; accepts path and format as CLI args.
# Usage: nu cat_helper.nu <path-or-empty> <format>

use ../ot.nu *
use ../nu-lib/lib/rope.nu *
use ../nu-lib/lib/render.nu

# Fixture store matching the test spec.
let store = {
    "Project A": {
        "": "intro"
        "Task 1": "do x"
        "Task 2": {
            "": "subgoal"
            "Sub a": "details"
        }
    }
    "loose": "value at root"
}

def fold-to-spec2 [k: string, v: any]: nothing -> record {
    let is_branch = (($v | describe) =~ "^record")
    let body = if $is_branch {
        $v | transpose k2 v2 | where k2 == "" | if ($in | is-empty) { "" } else { first | get v2 }
    } else {
        $v | into string
    }
    let kids = if $is_branch {
        $v | transpose k2 v2 | where k2 != "" | each {|r2| fold-to-spec2 $r2.k2 $r2.v2}
    } else { [] }
    let spec = {label: {key: $k}, fields: {}, children: $kids}
    if ($body | str length) > 0 { $spec | insert body $body } else { $spec }
}

def cat-impl-pure [path: string, format: string] {
    let norm_path = if ($path | is-empty) { null } else { $path | str trim --right --char "/" }
    let node = if $norm_path == null { ot-cat $store } else { ot-cat $store $norm_path }
    let logical = if (($node | describe) =~ "^record") {
        if $norm_path == null {
            $node | transpose k2 v2 | where k2 != "" | each {|r| fold-to-spec2 $r.k2 $r.v2}
        } else {
            let key = ($norm_path | split row "/" | last)
            [(fold-to-spec2 $key $node)]
        }
    } else {
        let leaf_key = ($norm_path | default "value" | split row "/" | last)
        let spec = {label: {key: $leaf_key}, fields: {}, children: []}
        let body = ($node | into string)
        [ (if ($body | str length) > 0 { $spec | insert body $body } else { $spec }) ]
    }
    $logical | rope md | render walk {format: $format}
}

def main [path: string = "", format: string = "text"] {
    print (cat-impl-pure $path $format)
}
