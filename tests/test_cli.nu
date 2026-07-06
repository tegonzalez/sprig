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

# Like sprig, but routes through run-sprig directly (bypasses def main signature parser).
# Required for args that contain flag-like tokens (-n, -f) that def main does not declare.
def sprig-raw [store: string, ...args: string] {
    let nu_list = ($args | each {|a| $"\"($a | str replace --all '\\' '\\\\' | str replace --all '"' '\\"')\"" } | str join " ")
    let nu_list = $"[($nu_list)]"
    let tmp = (mktemp --suffix ".nu")
    $"use \"($sprig_nu)\" run-sprig\nrun-sprig ($nu_list)\n" | save --force $tmp
    let out = (with-env {SPRIG_STORE: $store} { ^nu $tmp })
    rm -f $tmp
    $out
}

def sprig-raw-complete [store: string, ...args: string] {
    let nu_list = ($args | each {|a| $"\"($a | str replace --all '\\' '\\\\' | str replace --all '"' '\\"')\"" } | str join " ")
    let nu_list = $"[($nu_list)]"
    let tmp = (mktemp --suffix ".nu")
    $"use \"($sprig_nu)\" run-sprig\nrun-sprig ($nu_list)\n" | save --force $tmp
    let out = (with-env {SPRIG_STORE: $store} { ^nu $tmp | complete })
    rm -f $tmp
    $out
}

# Like sprig-raw, but merges extra env vars (e.g. SPRIG_WRITE_SCOPE)
# on top of SPRIG_STORE for one invocation.
def sprig-env [store: string, extra_env: record, ...args: string] {
    let nu_list = ($args | each {|a| $"\"($a | str replace --all '\\' '\\\\' | str replace --all '"' '\\"')\"" } | str join " ")
    let nu_list = $"[($nu_list)]"
    let tmp = (mktemp --suffix ".nu")
    $"use \"($sprig_nu)\" run-sprig\nrun-sprig ($nu_list)\n" | save --force $tmp
    let env_rec = ({SPRIG_STORE: $store} | merge $extra_env)
    let out = (with-env $env_rec { ^nu $tmp })
    rm -f $tmp
    $out
}

def sprig-env-complete [store: string, extra_env: record, ...args: string] {
    let nu_list = ($args | each {|a| $"\"($a | str replace --all '\\' '\\\\' | str replace --all '"' '\\"')\"" } | str join " ")
    let nu_list = $"[($nu_list)]"
    let tmp = (mktemp --suffix ".nu")
    $"use \"($sprig_nu)\" run-sprig\nrun-sprig ($nu_list)\n" | save --force $tmp
    let env_rec = ({SPRIG_STORE: $store} | merge $extra_env)
    let out = (with-env $env_rec { ^nu $tmp | complete })
    rm -f $tmp
    $out
}

def cases [] { [

    # ── set form (sprig key=value) ────────────────────────────────────────────

    {name: "cli-set-01-set-and-read-leaf"
     iut: {|_| with-store {|s|
         sprig $s "mykey=hello"
         sprig $s "mykey" | str trim
     }}
     input: null
     expected: "hello"
     runner: "value"}

    {name: "cli-set-02-overwrite-existing-leaf"
     iut: {|_| with-store {|s|
         sprig $s "k=first"
         sprig $s "k=second"
         sprig $s "k" | str trim
     }}
     input: null
     expected: "second"
     runner: "value"}

    {name: "cli-set-03-lifo-new-key-lands-at-head"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         sprig $s "b=2"
         sprig $s "^c=3"
         open --raw $s | from json | columns | first
     }}
     input: null
     expected: "c"
     runner: "value"}

    {name: "cli-set-04-lifo-existing-key-moves-to-head"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         sprig $s "b=2"
         sprig $s "c=old"
         sprig $s "^c=new"
         open --raw $s | from json | columns | first
     }}
     input: null
     expected: "c"
     runner: "value"}

    {name: "cli-set-05-lifo-echo-shows-clean-key"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         sprig $s "^b=2" | lines | last
     }}
     input: null
     expected: "b"
     runner: "value"}

    # ── auto-vivify / pop ────────────────────────────────────────────────────

    {name: "cli-vivify-01-child-write-creates-branch-visible-in-lf"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s lf | str contains "auth"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-vivify-02-leaf-promoted-to-branch-on-child-write"
     iut: {|_| with-store {|s|
         sprig $s "auth=task"
         sprig $s "auth/constraints=no migrations"
         sprig $s lf | str contains "auth"
     }}
     input: null
     expected: true
     runner: "value"}

    # ── lf ───────────────────────────────────────────────────────────────────

    {name: "cli-lf-01-lists-keys"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         sprig $s "b=2"
         let out = (sprig $s lf)
         ($out | str contains "a") and ($out | str contains "b")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-02-filter-narrows-output"
     iut: {|_| with-store {|s|
         sprig $s "todos/foo=foo-value"
         sprig $s "todos/bar=bar-value"
         let out = (sprig $s lf "todos/foo")
         ($out | str contains "foo") and not ($out | str contains "bar")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-03-no-trash-in-default-lf"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s rm "auth/"
         sprig $s lf | str contains "_trash"
     }}
     input: null
     expected: false
     runner: "value"}

    # ── cat ──────────────────────────────────────────────────────────────────

    {name: "cli-cat-01-renders-leaf-value"
     iut: {|_| with-store {|s|
         sprig $s "mykey=hello world"
         sprig $s cat "mykey/" | str contains "hello world"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-cat-02-renders-branch-as-markdown"
     iut: {|_| with-store {|s|
         sprig $s "auth=my branch"
         sprig $s "auth/goal=JWT"
         sprig $s cat "auth/" | str contains "my branch"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-cat-03-full-cat-hides-trash"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s rm "auth/"
         sprig $s cat | str contains "_trash"
     }}
     input: null
     expected: false
     runner: "value"}

    {name: "cli-cat-04-explicit-trash-path-still-works"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s rm "auth/"
         sprig-exit $s cat _trash
     }}
     input: null
     expected: 0
     runner: "value"}

    {name: "cli-lf-trash-01-explicit-trash-listing-works"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s rm "auth/"
         let root_out = (sprig-raw $s "lf")
         let trash_out = (sprig-raw $s "lf" "_trash/")
         (not ($root_out | str contains "_trash")) and ($trash_out | str contains "# _trash") and ($trash_out | str contains "auth-") and not ($trash_out | str contains "auth@")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-rm-trash-01-trash-leaf-entry-hard-deletes"
     iut: {|_| with-store {|s|
         sprig $s "registry=value"
         sprig $s rm registry
         let key = (open --raw $s | from json | get _trash | columns | first)
         sprig $s rm $"_trash/($key)"
         (open --raw $s | from json | get _trash | columns | is-empty)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-rm-trash-02-trash-branch-entry-hard-deletes"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s rm "auth/"
         let key = (open --raw $s | from json | get _trash | columns | first)
         sprig $s rm $"_trash/($key)/"
         (open --raw $s | from json | get _trash | columns | is-empty)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-rm-trash-03-trash-root-hard-deletes-trash-branch"
     iut: {|_| with-store {|s|
         sprig $s "registry=value"
         sprig $s rm registry
         sprig $s rm "_trash/"
         (open --raw $s | from json | get --optional _trash) == null
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-rm-trash-04-trash-prefix-normal-key-archives"
     iut: {|_| with-store {|s|
         sprig $s "_trashcan=value"
         sprig $s rm "_trashcan"
         let store = (open --raw $s | from json)
         let trash_key = ($store | get _trash | columns | first)
         (($store | get --optional _trashcan) == null) and ($trash_key | str starts-with "_trashcan-") and not ($trash_key | str contains "@")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-cat-05-leaf-inside-branch"
     iut: {|_| with-store {|s|
         sprig $s "tool-guide=guide"
         sprig $s "tool-guide/todo-pattern=every todo is a branch"
         sprig $s cat "tool-guide/todo-pattern/" | str contains "every todo is a branch"
     }}
     input: null
     expected: true
     runner: "value"}


    {name: "cat-lock-crud-01-display-set-clear-levels"
     iut: {|_| with-store {|s|
         sprig $s "docs/item=content"
         let initial = (sprig $s cat-lock "docs/" | str trim)
         sprig $s cat-lock "docs/" "1"
         let set_one = (sprig $s cat-lock "docs/" | str trim)
         sprig $s cat-lock "docs/" "2"
         let set_two = (sprig $s cat-lock "docs/" | str trim)
         sprig-raw $s "cat-lock" "docs/" "--clear"
         let cleared = (sprig $s cat-lock "docs/" | str trim)
         sprig $s cat-lock "docs/" "1"
         sprig $s cat-lock "docs/" "0"
         let zero_level = (sprig $s cat-lock "docs/" | str trim)
         [$initial $set_one $set_two $cleared $zero_level]
     }}
     input: null
     expected: ["0" "1" "2" "0" "0"]
     runner: "value"}

    {name: "cat-lock-invalid-01-rejects-level-3"
     iut: {|_| with-store {|s|
         sprig $s "docs/item=content"
         let result = (sprig-raw-complete $s "cat-lock" "docs/" "3")
         [$result.exit_code ($result.stderr | str contains "invalid-cat-lock-level")]
     }}
     input: null
     expected: [1 true]
     runner: "value"}

    {name: "cat-lock-cat-locked-01-no-force-exits-2"
     iut: {|_| with-store {|s|
         sprig $s "docs/item=content"
         sprig $s cat-lock "docs/" "1"
         let result = (sprig-raw-complete $s "cat" "docs/")
         [$result.exit_code ($result.stderr | str contains "cat-locked")]
     }}
     input: null
     expected: [2 true]
     runner: "value"}

    {name: "cat-lock-🌱sprig-01-help-displays-name"
     iut: {|_| with-store {|s|
         sprig-raw $s "cat-lock" "--help" | str contains "🌱sprig"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cat-lock-force-01-full-force-matrix"
     iut: {|_| with-store {|s|
         sprig $s "level1/item=one"
         sprig $s "level2/item=two"
         sprig $s cat-lock "level1/" "1"
         sprig $s cat-lock "level2/" "2"
         let no_force_level1 = (sprig-raw-complete $s "cat" "level1/" | get exit_code)
         let no_force_level2 = (sprig-raw-complete $s "cat" "level2/" | get exit_code)
         let short_force_level1 = (sprig-raw-complete $s "cat" "level1/" "-F" | get exit_code)
         let long_force_level1 = (sprig-raw-complete $s "cat" "level1/" "--force" | get exit_code)
         let short_force_level2 = (sprig-raw-complete $s "cat" "level2/" "-F" | get exit_code)
         let long_force_level2 = (sprig-raw-complete $s "cat" "level2/" "--force" | get exit_code)
         let double_force_level2 = (sprig-raw-complete $s "cat" "level2/" "-FF" | get exit_code)
         [
             $no_force_level1
             $no_force_level2
             $short_force_level1
             $long_force_level1
             $short_force_level2
             $long_force_level2
             $double_force_level2
         ]
     }}
     input: null
     expected: [2 2 0 0 2 2 0]
     runner: "value"}

    {name: "cat-lock-force-02-cat--f-json-after-command-selects-format"
     iut: {|_| with-store {|s|
         sprig $s "root=top content"
         let dto = (sprig-raw $s "cat" "-f" "json" "root/" | from json)
         [($dto | first | get name) ($dto | first | get body)]
     }}
     input: null
     expected: ["root" "top content"]
     runner: "value"}

    {name: "cat-lock-force-03-text-forced-cat-output-shows-ascii-lock-markers"
     iut: {|_| with-store {|s|
         sprig $s "docs/intro=one"
         sprig $s "docs/secure/item=two"
         sprig $s cat-lock "docs/" "1"
         sprig $s cat-lock "docs/secure/" "2"
         let out = (sprig-raw $s "cat" "docs/" "-FF")
         ($out | str contains "[cat-lock:1]") and ($out | str contains "[cat-lock:2]")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cat-lock-force-04-utf8-forced-cat-output-shows-lock-glyphs"
     iut: {|_| with-store {|s|
         sprig $s "docs/intro=one"
         sprig $s "docs/secure/item=two"
         sprig $s cat-lock "docs/" "1"
         sprig $s cat-lock "docs/secure/" "2"
         let out = (sprig-raw $s "--format" "utf8" "cat" "docs/" "-FF")
         ($out | str contains "# docs 🔒") and ($out | str contains "## secure 🔒🔒") and not ($out | str contains "[cat-lock:")
     }}
     input: null
     expected: true
     runner: "value"}


    {name: "cat-lock-level-flags-01-md-short-and-long-set-lock"
     iut: {|_| with-store {|s|
         "# Title\nbody" | with-env {SPRIG_STORE: $s} { ^nu $sprig_nu "md" "short-md" "-l" "1" }
         "# Title\nbody" | with-env {SPRIG_STORE: $s} { ^nu $sprig_nu "md" "long-md" "--lock-level" "2" }
         [
             (sprig $s cat-lock "short-md/" | str trim)
             (sprig $s cat-lock "long-md/" | str trim)
         ]
     }}
     input: null
     expected: ["1" "2"]
     runner: "value"}

    {name: "cat-lock-level-flags-02-mv-cp-prop-set-lock"
     iut: {|_| with-store {|s|
         sprig $s "move-src/item=one"
         sprig $s "copy-src/item=two"
         sprig $s "copy-container/existing=target"
         sprig $s "prop-branch/item=three"
         sprig-raw $s "mv" "move-src" "move-dst" "-l" "1"
         sprig-raw $s "cp" "copy-src" "copy-container/" "-l" "2"
         sprig-raw $s "prop" "prop-branch=own value" "--lock-level" "1"
         [
             (sprig $s cat-lock "move-dst/" | str trim)
             (sprig $s cat-lock "copy-container/copy-src/" | str trim)
             (sprig $s cat-lock "prop-branch/" | str trim)
         ]
     }}
     input: null
     expected: ["1" "2" "1"]
     runner: "value"}

    {name: "cat-lock-level-flags-03-zero-clears-lock"
     iut: {|_| with-store {|s|
         sprig $s "docs/item=content"
         sprig $s cat-lock "docs/" "2"
         sprig-raw $s "prop" "docs=updated" "-l" "0"
         sprig $s cat-lock "docs/" | str trim
     }}
     input: null
     expected: "0"
     runner: "value"}

    {name: "cat-lock-level-flags-04-invalid-levels-fail-without-lock"
     iut: {|_| with-store {|s|
         sprig $s "seed=value"
         sprig $s "move-src/item=one"
         sprig $s "copy-src/item=two"
         sprig $s "copy-container/existing=target"
         sprig $s "prop-branch/item=three"
         let md_result = ("# Title\nbody" | with-env {SPRIG_STORE: $s} { ^nu $sprig_nu "md" "bad-md" "-l" "3" | complete })
         let mv_result = (sprig-raw-complete $s "mv" "move-src" "move-dst" "-l" "9")
         let cp_result = (sprig-raw-complete $s "cp" "copy-src" "copy-container/" "--lock-level" "bad")
         let prop_result = (sprig-raw-complete $s "prop" "prop-branch=own value" "-l" "bad")
         [
             ($md_result.exit_code != 0)
             ($md_result.stderr | str contains "invalid-cat-lock-level")
             (sprig $s cat-lock "bad-md/" | str trim)
             ($mv_result.exit_code != 0)
             ($mv_result.stderr | str contains "invalid-cat-lock-level")
             (sprig $s cat-lock "move-dst/" | str trim)
             ($cp_result.exit_code != 0)
             ($cp_result.stderr | str contains "invalid-cat-lock-level")
             (sprig $s cat-lock "copy-container/copy-src/" | str trim)
             ($prop_result.exit_code != 0)
             ($prop_result.stderr | str contains "invalid-cat-lock-level")
             (sprig $s cat-lock "prop-branch/" | str trim)
         ]
     }}
     input: null
     expected: [true true "0" true true "0" true true "0" true true "0"]
     runner: "value"}

    {name: "cat-lock-level-flags-05-leaf-results-reject-lock-level"
     iut: {|_| with-store {|s|
         sprig $s "prop-leaf=initial"
         sprig $s "move-leaf=move"
         sprig $s "copy-leaf=copy"
         sprig $s "copy-container/existing=target"
         let prop_result = (sprig-raw-complete $s "prop" "prop-leaf=updated" "-l" "1")
         let mv_result = (sprig-raw-complete $s "mv" "move-leaf" "move-dst" "-l" "1")
         let cp_result = (sprig-raw-complete $s "cp" "copy-leaf" "copy-container/" "-l" "2")
         [
             ($prop_result.exit_code != 0)
             ($prop_result.stderr | str contains "--lock-level requires a branch")
             (sprig $s cat-lock "prop-leaf" | str trim)
             (sprig $s "prop-leaf" | str trim)
             ($mv_result.exit_code != 0)
             ($mv_result.stderr | str contains "--lock-level requires a branch")
             (sprig $s cat-lock "move-dst" | str trim)
             (sprig $s "move-leaf" | str trim)
             ($cp_result.exit_code != 0)
             ($cp_result.stderr | str contains "--lock-level requires a branch")
             (sprig $s cat-lock "copy-container/copy-leaf" | str trim)
             (sprig $s "copy-leaf" | str trim)
         ]
     }}
     input: null
     expected: [true true "0" "initial" true true "0" "move" true true "0" "copy"]
     runner: "value"}

    {name: "cat-lock-level-flags-06-read-and-rm-do-not-set-lock"
     iut: {|_| with-store {|s|
         sprig $s "docs/item=content"
         sprig $s "victim=value"
         let lf_result = (sprig-raw-complete $s "lf" "docs/" "-l" "1")
         let cat_result = (sprig-raw-complete $s "cat" "docs/" "-l" "1")
         let rm_result = (sprig-raw-complete $s "rm" "victim" "-l" "1")
         [
             ($lf_result.exit_code != 0)
             (sprig $s cat-lock "docs/" | str trim)
             ($cat_result.exit_code != 0)
             (sprig $s cat-lock "docs/" | str trim)
             ($rm_result.exit_code != 0)
             (sprig $s cat-lock "victim" | str trim)
             (sprig $s "victim" | str trim)
         ]
     }}
     input: null
     expected: [true "0" true "0" true "0" "value"]
     runner: "value"}

    # ── rm ───────────────────────────────────────────────────────────────────

    {name: "cli-rm-01-removes-leaf"
     iut: {|_| with-store {|s|
         sprig $s "k=v"
         sprig $s rm k
         sprig-exit $s k
     }}
     input: null
     expected: 1
     runner: "value"}

    {name: "cli-rm-02-removes-branch-with-trailing-slash"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s rm "auth/"
         sprig $s lf | str contains "auth/"
     }}
     input: null
     expected: false
     runner: "value"}

    # ── mv ───────────────────────────────────────────────────────────────────

    {name: "cli-mv-01-moves-leaf-into-existing-branch"
     iut: {|_| with-store {|s|
         sprig $s "k=val"
         sprig $s "dest/x=placeholder"
         sprig $s mv k "dest/"
         sprig $s "dest/k" | str trim
     }}
     input: null
     expected: "val"
     runner: "value"}

    {name: "cli-mv-02-newname-caret-renames-and-head-inserts"
     iut: {|_| with-store {|s|
         sprig $s "a/x=val"
         sprig $s "b/z=other"
         let out = (sprig $s mv "a/x" "b/y^")
         let val = (sprig $s "b/y" | str trim)
         let old_gone = (sprig-exit $s "a/x")
         let is_first = (open --raw $s | from json | get b | columns | first)
         let display = ($out | lines | last | str trim)
         [$val $old_gone $is_first $display]
     }}
     input: null
     expected: ["val" 1 "y" "b/y"]
     runner: "value"}

    {name: "cli-mv-03-newname-caret-anchor-inserts-before-anchor"
     iut: {|_| with-store {|s|
         sprig $s "a/x=val"
         sprig $s "b/p=first"
         sprig $s "b/z=second"
         let out = (sprig $s mv "a/x" "b/y^z")
         let val = (sprig $s "b/y" | str trim)
         let old_gone = (sprig-exit $s "a/x")
         let b_keys = (open --raw $s | from json | get b | columns)
         let y_idx = ($b_keys | enumerate | where item == "y" | first | get index)
         let z_idx = ($b_keys | enumerate | where item == "z" | first | get index)
         let display = ($out | lines | last | str trim)
         [$val $old_gone ($y_idx < $z_idx) $display]
     }}
     input: null
     expected: ["val" 1 true "b/y"]
     runner: "value"}

    {name: "cli-mv-04-implicit-newname-caret-routes-to-src-parent"
     iut: {|_| with-store {|s|
         sprig $s "a/x=val"
         sprig $s "a/z=other"
         let out = (sprig $s mv "a/x" "y^")
         let val = (sprig $s "a/y" | str trim)
         let old_gone = (sprig-exit $s "a/x")
         let a_keys = (open --raw $s | from json | get a | columns)
         let is_first = ($a_keys | first)
         let display = ($out | lines | last | str trim)
         [$val $old_gone $is_first $display]
     }}
     input: null
     expected: ["val" 1 "y" "a/y"]
     runner: "value"}

    {name: "cli-mv-04b-newname-at-caret-expands-at-in-key-at-head"
     iut: {|_| with-store {|s|
         sprig $s "a/x=val"
         sprig $s "b/z=other"
         let out = (sprig $s mv "a/x" "b/task-@^")
         let b_keys = (open --raw $s | from json | get b | columns)
         let new_key = ($b_keys | first)
         let old_gone = (sprig-exit $s "a/x")
         let val = (sprig $s $"b/($new_key)" | str trim)
         let key_starts_with_task = ($new_key | str starts-with "task-")
         let is_first = ($new_key == ($b_keys | first))
         [$old_gone $key_starts_with_task $is_first $val]
     }}
     input: null
     expected: [1 true true "val"]
     runner: "value"}

    {name: "cli-mv-05-self-move-exits-nonzero"
     iut: {|_| with-store {|s|
         sprig $s "a=val"
         sprig-exit $s mv a a
     }}
     input: null
     expected: 1
     runner: "value"}

    # ── chain ────────────────────────────────────────────────────────────────

    {name: "cli-chain-01-two-writes-atomic"
     iut: {|_| with-store {|s|
         sprig $s "a=1" "!" "b=2"
         let a = (sprig $s a | str trim)
         let b = (sprig $s b | str trim)
         [$a $b]
     }}
     input: null
     expected: ["1" "2"]
     runner: "value"}

    {name: "cli-chain-02-set-then-read"
     iut: {|_| with-store {|s|
         # write emits ---\n<key>; read emits the value — both on stdout
         sprig $s "mykey=hello" "!" "mykey" | str trim
     }}
     input: null
     expected: "---\nmykey\nhello"
     runner: "value"}

    {name: "cli-chain-03-read-only-lf-ignores-existing-lock"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         let lock = $"($s).lock"
         mkdir $lock
         let result = (sprig-raw-complete $s "lf")
         let lock_still_exists = ($lock | path exists)
         rm --recursive --force $lock
         [$result.exit_code ($result.stdout | str contains "a") $lock_still_exists]
     }}
     input: null
     expected: [0 true true]
     runner: "value"}

    {name: "cli-chain-04-read-only-prop-and-cat-lock-ignore-existing-lock"
     iut: {|_| with-store {|s|
         sprig $s "docs/item=value"
         sprig $s "cat-lock" "docs/" "1"
         let lock = $"($s).lock"
         mkdir $lock
         let prop_result = (sprig-raw-complete $s "docs/item")
         let lock_after_prop = ($lock | path exists)
         let inspect_result = (sprig-raw-complete $s "cat-lock" "docs/")
         let lock_after_inspect = ($lock | path exists)
         rm --recursive --force $lock
         [
             $prop_result.exit_code
             ($prop_result.stdout | str trim)
             $lock_after_prop
             $inspect_result.exit_code
             ($inspect_result.stdout | str trim)
             $lock_after_inspect
         ]
     }}
     input: null
     expected: [0 "value" true 0 "1" true]
     runner: "value"}

    {name: "cli-chain-05-read-only-missing-store-does-not-create-file"
     iut: {|_| with-store {|s|
         let result = (sprig-raw-complete $s "lf")
         [$result.exit_code ($s | path exists)]
     }}
     input: null
     expected: [0 false]
     runner: "value"}

    # ── stdin form ───────────────────────────────────────────────────────────

    {name: "cli-stdin-01-reads-piped-value"
     iut: {|_| with-store {|s|
         "hello" | with-env {SPRIG_STORE: $s} { ^nu $sprig_nu "k=-" }
         sprig $s k | str trim
     }}
     input: null
     expected: "hello"
     runner: "value"}

    # ── lf -n (head limit) ───────────────────────────────────────────────────

    {name: "cli-lf-04-head-limits-output"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         sprig $s "b=2"
         sprig $s "c=3"
         sprig $s "d=4"
         sprig-raw $s "lf" "-n" "2" "-f" "json" | from json | get rows | length
     }}
     input: null
     expected: 2
     runner: "value"}

    {name: "cli-lf-05-head-with-scope"
     iut: {|_| with-store {|s|
         sprig $s "todos/a=1"
         sprig $s "todos/b=2"
         sprig $s "todos/c=3"
         sprig-raw $s "lf" "todos/" "-n" "1" "-f" "json" | from json | get rows | length
     }}
     input: null
     expected: 1
     runner: "value"}

    {name: "cli-lf-06-like-pattern-returns-matched-depth"
     iut: {|_| with-store {|s|
         sprig $s "a/ba/x=1"
         sprig $s "a/bb/y=2"
         let dto = (sprig-raw $s "lf" "a/b%" "-f" "json" | from json)
         let keys = ($dto.rows | get key)
         $dto.scope == "a" and ($keys | any { $in == "ba/" }) and ($keys | any { $in == "bb/" })
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-07-like-trailing-slash-returns-children"
     iut: {|_| with-store {|s|
         sprig $s "a/ba/x=1"
         sprig $s "a/bb/y=2"
         let out = (sprig-raw $s "lf" "a/b%/" "-f" "json")
         let leaf_keys = ($out | lines
             | where { ($in | str trim) | str starts-with '"key"' }
             | each { $in | str trim | split row ": " | last | str trim --char "," | str trim --char '"' })
         ($leaf_keys | any { $in == "x" }) and ($leaf_keys | any { $in == "y" }) and not ($leaf_keys | any { $in == "a/ba/" }) and not ($leaf_keys | any { $in == "a/bb/" })
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-08-double-percent-no-duplicates"
     iut: {|_| with-store {|s|
         sprig $s "a/b/done/x=1"
         sprig $s "a/c/done/y=2"
         let out = (sprig-raw $s "lf" "a/%%/done")
         let labels = ($out | lines | where { $in | str starts-with "# " } | each { $in | str trim })
         ($labels | length) == ($labels | uniq | length)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-09-wildcard-single-match-labeled"
     iut: {|_| with-store {|s|
         sprig $s "a/x=1"
         let dto = (sprig-raw $s "lf" "a/%" "-f" "json" | from json)
         let keys = ($dto.rows | get key)
         $dto.scope == "a" and ($keys | any { $in == "x" })
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-10-wildcard-multi-grouped-by-stem"
     iut: {|_| with-store {|s|
         sprig $s "a/x/done=1"
         sprig $s "a/y/done=2"
         let dto = (sprig-raw $s "lf" "a/%/done" "-f" "json" | from json)
         let scopes = ($dto.groups | get scope)
         let keys = ($dto.groups | each { |g| $g.rows | get key | first })
         $dto.scope == "a" and ($scopes | any { $in == "a/x" }) and ($scopes | any { $in == "a/y" }) and ($keys | all { $in == "done" })
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-11-exact-path-no-label"
     iut: {|_| with-store {|s|
         sprig $s "a/x=1"
         sprig $s "a/y=2"
         let out = (sprig-raw $s "lf" "a/")
         let no_label = not ($out | lines | any { ($in | str trim | str ends-with "/") and not ($in | str contains "|") })
         $no_label
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-12-expr-filters-value-exact"
     iut: {|_| with-store {|s|
         sprig $s "a/x=match"
         sprig $s "a/y=nomatch"
         let rows = (sprig-raw $s "lf" "a/:match" "-f" "json" | from json | get rows)
         ($rows | length) == 1 and ($rows | get key | first) == "x" and ($rows | get value | first) == "match"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-lf-13-expr-filters-value-like"
     iut: {|_| with-store {|s|
         sprig $s "a/x=match"
         sprig $s "a/y=nomatch"
         let dto = (sprig-raw $s "lf" "a/%:match" "-f" "json" | from json)
         let rows = $dto.rows
         $dto.scope == "a" and ($rows | length) == 1 and ($rows | get key | first) == "x" and ($rows | get value | first) == "match"
     }}
     input: null
     expected: true
     runner: "value"}

    # ── rn ───────────────────────────────────────────────────────────────────

    {name: "cli-rn-01-renames-leaf-in-place"
     iut: {|_| with-store {|s|
         sprig $s "old=hello"
         sprig $s mv old new
         let new_val = (sprig $s new | str trim)
         let old_gone = (sprig-exit $s old)
         [$new_val $old_gone]
     }}
     input: null
     expected: ["hello" 1]
     runner: "value"}

    {name: "cli-rn-02-renames-branch-preserving-subtree"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s mv auth security
         let goal = (sprig $s "security/goal" | str trim)
         let old_gone = (sprig-exit $s "auth/goal")
         [$goal $old_gone]
     }}
     input: null
     expected: ["JWT" 1]
     runner: "value"}

    {name: "cli-rn-03-errors-when-new-id-already-exists"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         sprig $s "b=2"
         sprig-exit $s mv a b
     }}
     input: null
     expected: 3
     runner: "value"}

    # ── leading '/' ──────────────────────────────────────────────────────────

    {name: "cli-leading-slash-01-leading-slash-resolves-from-root"
     iut: {|_| with-store {|s|
         sprig $s "auth/goal=JWT"
         sprig $s "/auth/goal" | str trim
     }}
     input: null
     expected: "JWT"
     runner: "value"}

    # ── moniker with dots ─────────────────────────────────────────────────────

    {name: "cli-moniker-dot-01-version-key-stored-and-read"
     iut: {|_| with-store {|s|
         sprig $s "v1.2.3=first release"
         sprig $s "v1.2.3" | str trim
     }}
     input: null
     expected: "first release"
     runner: "value"}

    {name: "cli-moniker-dot-02-dotted-name-as-child"
     iut: {|_| with-store {|s|
         sprig $s "releases/v1.2.3=first release"
         sprig $s "releases/v1.2.3" | str trim
     }}
     input: null
     expected: "first release"
     runner: "value"}

    # ── user-authored marker idiom ───────────────────────────────────────────

    {name: "cli-marker-01-chain-can-write-user-authored-claimed-at-marker"
     iut: {|_| with-store {|s|
         sprig $s "todos/task/item=one"
         sprig $s "working/seed=x"
         sprig $s "mv" "todos/task" "working/" "!" "working/task/claimed-at/@=manual"
         let store = (open --raw $s | from json)
         let task = ($store | get working | get task)
         let marker = ($task | get claimed-at)
         let marker_key = ($marker | columns | where {|k| $k != ""} | first)
         [($task | get item) ($marker | get $marker_key)]
     }}
     input: null
     expected: ["one" "manual"]
     runner: "value"}

    # ── SPRIG_WRITE_SCOPE guard ───────────────────────────────────────────────

    {name: "cli-scope-01-unset-env-behaves-as-before"
     iut: {|_| with-store {|s|
         sprig $s "todos/task=hello"
         sprig $s "todos/task" | str trim
     }}
     input: null
     expected: "hello"
     runner: "value"}

    {name: "cli-scope-02-write-inside-scope-succeeds"
     iut: {|_| with-store {|s|
         sprig-env $s {SPRIG_WRITE_SCOPE: "todos"} "todos/task=hello"
         sprig $s "todos/task" | str trim
     }}
     input: null
     expected: "hello"
     runner: "value"}

    {name: "cli-scope-03-set-form-write-outside-scope-fails-and-store-untouched"
     iut: {|_| with-store {|s|
         let result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "todos"} "working/x=nope")
         let store_missing = (not ($s | path exists))
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied") $store_missing]
     }}
     input: null
     expected: [true true true]
     runner: "value"}

    {name: "cli-scope-04-md-outside-scope-fails"
     iut: {|_| with-store {|s|
         let tmp = (mktemp --suffix ".nu")
         let sprig_nu = $sprig_nu
         $"use \"($sprig_nu)\" run-sprig\nrun-sprig ['md' 'docs/guide']\n" | save --force $tmp
         let result = (with-env {SPRIG_STORE: $s, SPRIG_WRITE_SCOPE: "todos"} { "# Title\nbody" | ^nu $tmp | complete })
         rm -f $tmp
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied")]
     }}
     input: null
     expected: [true true]
     runner: "value"}

    {name: "cli-scope-05-mv-src-outside-scope-fails"
     iut: {|_| with-store {|s|
         sprig $s "todos/task=hello"
         sprig $s "working/seed=x"
         let result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "working"} "mv" "todos/task" "working/")
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied")]
     }}
     input: null
     expected: [true true]
     runner: "value"}

    {name: "cli-scope-06-mv-dst-outside-scope-fails"
     iut: {|_| with-store {|s|
         sprig $s "todos/task=hello"
         sprig $s "working/seed=x"
         let result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "todos"} "mv" "todos/task" "working/")
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied")]
     }}
     input: null
     expected: [true true]
     runner: "value"}

    {name: "cli-scope-07-mv-both-sides-in-multi-prefix-scope-succeeds"
     iut: {|_| with-store {|s|
         sprig $s "todos/task=hello"
         sprig $s "working/seed=x"
         sprig-env $s {SPRIG_WRITE_SCOPE: "todos:working"} "mv" "todos/task" "working/"
         sprig $s "working/task" | str trim
     }}
     input: null
     expected: "hello"
     runner: "value"}

    {name: "cli-scope-08-rm-outside-scope-fails"
     iut: {|_| with-store {|s|
         sprig $s "working/task=hello"
         let result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "todos"} "rm" "working/task")
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied") (sprig $s "working/task" | str trim)]
     }}
     input: null
     expected: [true true "hello"]
     runner: "value"}

    {name: "cli-scope-09-cat-lock-set-outside-scope-fails"
     iut: {|_| with-store {|s|
         sprig $s "working/item=content"
         let result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "todos"} "cat-lock" "working/" "1")
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied") (sprig $s cat-lock "working/" | str trim)]
     }}
     input: null
     expected: [true true "0"]
     runner: "value"}

    {name: "cli-scope-10-reads-unrestricted-when-scope-set"
     iut: {|_| with-store {|s|
         sprig $s "todos/task=hello"
         let lf_result  = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "working"} "lf")
         let cat_result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "working"} "cat" "todos/")
         let prop_result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "working"} "todos/task")
         [$lf_result.exit_code $cat_result.exit_code $prop_result.exit_code]
     }}
     input: null
     expected: [0 0 0]
     runner: "value"}

    {name: "cli-scope-11-cp-dst-outside-scope-fails-and-store-untouched"
     iut: {|_| with-store {|s|
         sprig $s "todos/task=hello"
         sprig $s "working/seed=x"
         let before = (open --raw $s)
         let result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "todos"} "cp" "todos/task" "working/")
         let after = (open --raw $s)
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied") ($before == $after)]
     }}
     input: null
     expected: [true true true]
     runner: "value"}

    {name: "cli-scope-12-dotdot-set-form-cannot-escape-scope"
     iut: {|_| with-store {|s|
         let result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "todos"} "todos/../done=x")
         let store_missing = (not ($s | path exists))
         [($result.exit_code != 0) ($result.stderr | str contains "write-scope-denied") ($result.stderr | str contains "done") $store_missing]
     }}
     input: null
     expected: [true true true true]
     runner: "value"}

    {name: "cli-scope-13-mv-cp-dotdot-final-key-aligns-scope-lock-and-output"
     iut: {|_| with-store {|s|
         sprig $s "a/task/item=one"
         sprig $s "done/seed=x"
         let mv_result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "a:done"} "mv" "a/task" "../done" "-l" "1")
         let mv_value = (sprig $s "done/task/item" | str trim)
         let mv_lock = (sprig $s cat-lock "done/task/" | str trim)

         sprig $s "b/task/item=two"
         sprig $s "copied/seed=x"
         let cp_result = (sprig-env-complete $s {SPRIG_WRITE_SCOPE: "b:copied"} "cp" "b/task" "../copied" "-l" "1")
         let cp_value = (sprig $s "copied/task/item" | str trim)
         let cp_lock = (sprig $s cat-lock "copied/task/" | str trim)

         [
             $mv_result.exit_code
             ($mv_result.stdout | str contains "done/task")
             $mv_value
             $mv_lock
             $cp_result.exit_code
             ($cp_result.stdout | str contains "copied/task")
             $cp_value
             $cp_lock
         ]
     }}
     input: null
     expected: [0 true "one" "1" 0 true "two" "1"]
     runner: "value"}

    # ── cat --depth ────────────────────────────────────────────────────────────

    {name: "cli-depth-01-depth-1-renders-root-and-children-not-grandchildren"
     iut: {|_| with-store {|s|
         sprig $s "a=root-val"
         sprig $s "a/b=b-val"
         sprig $s "a/b/c=c-val"
         let out = (sprig-raw $s "cat" "a/" "--depth" "1")
         [($out | str contains "root-val") ($out | str contains "b-val") (not ($out | str contains "c-val"))]
     }}
     input: null
     expected: [true true true]
     runner: "value"}

    {name: "cli-depth-02-depth-2-includes-grandchildren-not-great-grandchildren"
     iut: {|_| with-store {|s|
         sprig $s "a=root-val"
         sprig $s "a/b=b-val"
         sprig $s "a/b/c=c-val"
         sprig $s "a/b/c/d=d-val"
         let out = (sprig-raw $s "cat" "a/" "--depth" "2")
         [($out | str contains "b-val") ($out | str contains "c-val") (not ($out | str contains "d-val"))]
     }}
     input: null
     expected: [true true true]
     runner: "value"}

    {name: "cli-depth-03-omitted-flag-behaves-as-full-cat"
     iut: {|_| with-store {|s|
         sprig $s "a=root-val"
         sprig $s "a/b/c/d=d-val"
         let with_depth = (sprig $s cat "a/")
         let no_depth_flag = (sprig-raw $s "cat" "a/")
         $with_depth == $no_depth_flag
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cli-depth-04-zero-is-rejected"
     iut: {|_| with-store {|s|
         sprig $s "a/b=val"
         let result = (sprig-raw-complete $s "cat" "a/" "--depth" "0")
         [($result.exit_code != 0) ($result.stderr | str contains "invalid-depth")]
     }}
     input: null
     expected: [true true]
     runner: "value"}

    {name: "cli-depth-05-composes-with-cat-lock-still-blocks-unforced"
     iut: {|_| with-store {|s|
         sprig $s "a/b/c=val"
         sprig $s cat-lock "a/" "1"
         let result = (sprig-raw-complete $s "cat" "a/" "--depth" "1")
         [$result.exit_code ($result.stderr | str contains "cat-locked")]
     }}
     input: null
     expected: [2 true]
     runner: "value"}

    {name: "cli-depth-06-composes-with-force-still-depth-limited"
     iut: {|_| with-store {|s|
         sprig $s "a/b/c=val"
         sprig $s cat-lock "a/" "1"
         let out = (sprig-raw $s "cat" "a/" "--depth" "1" "-F")
         [($out | str contains "## b") (not ($out | str contains "### c"))]
     }}
     input: null
     expected: [true true]
     runner: "value"}

    {name: "cli-depth-07-full-store-cat-respects-depth"
     iut: {|_| with-store {|s|
         sprig $s "x=root-x"
         sprig $s "x/y/z=deep-z"
         let out = (sprig-raw $s "cat" "--depth" "1")
         [($out | str contains "root-x") ($out | str contains "y") (not ($out | str contains "deep-z"))]
     }}
     input: null
     expected: [true true true]
     runner: "value"}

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
