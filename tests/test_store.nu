#!/usr/bin/env nu

use ../nu-lib/lib/test.nu *
use ../store.nu *

def with-tmp [block: closure] {
    let tmp = (mktemp)
    rm $tmp
    let result = (try { do $block $tmp } catch {|e| rm -f $tmp; error make {msg: $e.msg}})
    rm -f $tmp
    $result
}

def cases [] { [
    {name: "st-01-store-load-on-missing-file-returns-empty-record"
     iut: {|_| with-tmp {|path| $env.SPRIG_STORE = $path; store-load}}
     input: null
     expected: {}}

    {name: "st-02-store-save-then-store-load-round-trips-a-nested-record"
     iut: {|i| with-tmp {|path|
         $env.SPRIG_STORE = $path
         store-save $i
         store-load
     }}
     input: {auth: {goal: "JWT", state: "ok"}, count: "3"}
     expected: {auth: {goal: "JWT", state: "ok"}, count: "3"}}

    {name: "st-03-sequential-store-saves-produce-valid-json"
     iut: {|_| with-tmp {|path|
         $env.SPRIG_STORE = $path
         store-save {a: "1"}
         store-save {b: "2"}
         store-load | describe
     }}
     input: null
     expected: "record<b: string>"}

    {name: "st-04-fold_store-env-var-overrides-default-path"
     iut: {|_| with-tmp {|path|
         $env.SPRIG_STORE = $path
         store-save {custom: "yes"}
         store-load | get custom
     }}
     input: null
     expected: "yes"}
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
