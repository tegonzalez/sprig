#!/usr/bin/env nu

use ./nu-lib/lib/render.nu
use ./nu-lib/lib/args.nu
use ./nu-lib/lib/pat.nu *
use ./nu-lib/lib/md.nu *
use ./nu-lib/lib/rstr.nu *
use ./nu-lib/lib/rope.nu *
use ./store.nu *
use ./ot.nu *

def sprig-spec [] {
    {
        name:             "🌱sprig"
        description:      "Ephemeral ordered object-tree store. State is location; insertion order is preserved. Use ! to chain commands atomically when any command mutates and as a lock-free snapshot when all commands read. @ expands in key segments to YYMMDD-HHmmss with suffixes on collision; ^ controls head/before-anchor placement. cat-lock levels 0/1/2 gate broad cat reads with -F/-FF force. rm moves recoverable content to _trash. SPRIG_STORE selects the store file; SPRIG_WRITE_SCOPE confines mutating command targets."
        fallback_command: "prop"
        global_flags: [
            {name: format,  short: f, value: "fmt",                  description: "Output format: rich | utf8 | plain | text | json  (default: rich on TTY, text otherwise)"}
            {name: verbose, short: v, bool: true,                     description: "Show all columns including kind"}
            {name: debug,   short: d, value: "N",   default: "0",    description: "Log verbosity: 1=info 2=debug 3=trace  (default: 0=warn)"}
        ]
        commands: [
            {name: "lf",   args: ["pat?"], flags: [{name: head, short: n, value: "n", description: "Limit output to first N rows"}, {name: type, short: t, default: "md-table", description: "Render type: md-table | table | md | tree (default: md-table)"}], description: "List or filter store entries; trailing / descends one level and groups children per matched parent; :expr post-filters by value"}
            {name: "cat",  args: ["path?"], flags: [{name: force, short: F, bool: true, counted: true, description: "Force cat through lock level 1 (-F, --force) or level 2 (-FF)"}, {name: depth, value: "n", description: "Limit subtree rendering depth (n=1: target's own value plus immediate children's values only)"}], description: "Render subtree as markdown"}
            {name: "cat-lock", args: ["path", "level?"], flags: [{name: clear, bool: true, description: "Clear cat lock"}], description: "Display, set, or clear cat lock level 0 | 1 | 2"}
            {name: "rm",   args: ["path"],       description: "Move to _trash (branch: trailing slash)"}
            {name: "mv",   args: ["src", "dst"], flags: [{name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on destination branch (0 clears)"}], description: "Move src. dst/ moves into existing container (src basename); dst (no slash) exact-relocates to that path (parent must exist, target must not); [newname]^[anchor] on last segment renames and positions"}
            {name: "cp",   args: ["src", "dst"], flags: [{name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on destination branch (0 clears)"}], description: "Copy src. dst/ copies into existing container (src basename); dst (no slash) exact-copies to that path (parent must exist, target must not); [newname]^[anchor] on last segment renames and positions"}

            {name: "md",   args: ["key"],   flags: [{name: key, short: k, value: "key", description: "Override branch key for the H1 heading; H1 body becomes branch description"}, {name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on imported branch (0 clears)"}], description: "Import stdin markdown as nested keys under key"}
            {name: "prop", args: ["token"], flags: [{name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on set-form branch target (0 clears)"}], description: "Set (key=value, ^key=value for head-insert) or read (key) a property"}
            {name: "status", args: [], flags: [{name: sources, value: "dir", description: "Compare ops/templates/guides source/imported-at metadata against source-file mtimes under dir"}], description: "Bounded store health report: size, trash ratio, root entry counts, cat-lock levels, optional catalog-drift"}
        ]
    }
}

def cat-lock-visual-marker [level: int] {
    match $level {
        1 => "🔒"
        2 => "🔒🔒"
        _ => ""
    }
}

def cat-lock-text-marker [level: int] {
    match $level {
        1 => "[cat-lock:1]"
        2 => "[cat-lock:2]"
        _ => ""
    }
}

def styled-label [label: string, depth: any = null] {
    if $depth == null {
        $label | rstr of
    } else {
        let h_level = ([$depth 6] | math min)
        $label | rstr of | rstr tag $"h($h_level)"
    }
}

def cat-lock-label-value [label: string, level: int, depth: any = null] {
    let visual_marker = (cat-lock-visual-marker $level)
    let text_marker = (cat-lock-text-marker $level)
    let visual = if ($visual_marker | is-empty) {
        styled-label $label $depth
    } else {
        (styled-label $label $depth) | rstr cat ($" ($visual_marker)" | rstr of | rstr tag "muted")
    }
    let text = if ($text_marker | is-empty) {
        $label
    } else {
        $"($label) ($text_marker)"
    }
    {_fmt: {rich: $visual, utf8: $visual, plain: $text, text: $text, json: $label}}
}

def row-with-cat-lock [row: record, store: record, abs_path: any] {
    let kind = ($row | get --optional kind | default "")
    let path = if $abs_path != null {
        $abs_path
    } else {
        $row.key | str trim --right --char "/"
    }
    let level = if $kind == "branch" {
        (ot-cat-lock-get $path $store).output
    } else {
        0
    }
    $row | upsert cat_lock $level
}

def row-display-key [row: record] {
    cat-lock-label-value ($row.key | into string) ($row | get --optional cat_lock | default 0)
}

def rows-for-human [rows: list, verbose: bool] {
    let displayed = $rows | each {|r| $r | update key (row-display-key $r)}
    if $verbose {
        $displayed | reject -o _abs_path
    } else {
        $displayed | reject -o kind cat_lock _abs_path
    }
}

def rows-for-json [rows: list] {
    $rows | each {|r|
        {
            key: ($r.key | into string)
            value: ($r.value | into string)
            kind: ($r | get --optional kind | default "leaf")
            cat_lock: ($r | get --optional cat_lock | default 0)
        }
    }
}

def print-lf-json [scope: string, cat_lock: int, rows: list, groups: any = null] {
    let dto = if $groups == null {
        {scope: $scope, cat_lock: $cat_lock, rows: (rows-for-json $rows)}
    } else {
        {
            scope: $scope
            cat_lock: $cat_lock
            groups: ($groups | each {|g|
                {
                    scope: $g.scope
                    cat_lock: $g.cat_lock
                    rows: (rows-for-json $g.rows)
                }
            })
        }
    }
    print ($dto | to json --indent 2)
}

# max_depth (null = unlimited, preserves prior behavior) bounds subtree rendering:
# max_depth=1 renders the root's own value plus immediate children's values only
# (children render with no further children of their own). Depth limiting never
# bypasses cat-lock: label styling/lock lookups still run at every rendered node.
def fold-to-spec [k: string, v: any, depth: int = 1, cat_path: any = null, store: any = null, max_depth: any = null] {
    let is_branch = (($v | describe) =~ "^record")
    let body_raw = if $is_branch { $v | transpose ck cv | where ck == "" | if ($in | is-empty) { "" } else { first | get cv } } else { $v | into string }
    let body = if ($body_raw | describe) =~ "^record" { "" } else { $body_raw | into string }
    let depth_exhausted = ($max_depth != null) and ($depth >= (1 + $max_depth))
    let kids = if $is_branch and not $depth_exhausted {
        $v | transpose ck cv | where ck != "" | each {|r|
            let child_path = if $cat_path == null {
                null
            } else if ($cat_path | is-empty) {
                $r.ck
            } else {
                $"($cat_path)/($r.ck)"
            }
            fold-to-spec $r.ck $r.cv ($depth + 1) $child_path $store $max_depth
        }
    } else { [] }
    # Simple logical-node: plain string label; rope md handles heading styling.
    let fields = {}
    let label = if $is_branch and $store != null and $cat_path != null {
        let level = (ot-cat-lock-get $cat_path $store).output
        cat-lock-label-value $k $level $depth
    } else {
        $k
    }
    let spec = {label: {key: $label}, fields: $fields, children: $kids}
    if ($body | str length) > 0 { $spec | merge {body: $body} } else { $spec }
}

# Convert a single lf row record {key, value} to a leaf logical-node.
# Pure conversion: passes value verbatim. Width, clipping, newline handling,
# and ellipsis are render.nu walk's concern — not this tool's.
def row-to-logical [row: record, depth: any = null] {
    let label_key = if ($row | get --optional cat_lock | default 0) > 0 {
        cat-lock-label-value ($row.key | into string) ($row | get --optional cat_lock | default 0) $depth
    } else if $depth == null {
        $row.key
    } else {
        cat-lock-label-value ($row.key | into string) 0 $depth
    }
    let val = ($row | get value)
    {label: {key: $label_key}, fields: {value: ($val | into string)}}
}

def lf-render [rows: list, format: any] {
    # Render a flat list of {key, value} rows as a table via rope table + render walk.
    # When format is null, render walk defers to render-env for TTY-driven format selection.
    let cfg = if $format != null { {format: $format} } else { {} }
    $rows | rope table --columns {value: {weight: 1}} | render walk $cfg
}

def err-exit [msg: string, code: int] {
    print --stderr $"Error: ($msg)"
    exit $code
}

def map-err [e: record] {
    let msg  = $e.msg
    let code = if ($msg | str starts-with "not-found")                      { 1
    } else if ($msg | str starts-with "lock")                               { 2
    } else if ($msg | str starts-with "cat-locked")                         { 2
    } else if ($msg | str starts-with "type-mismatch")                      { 3
    } else if ($msg | str starts-with "already-exists")                     { 3
    } else if ($msg | str starts-with "flat-entries-exist")                 { 3
    } else if ($msg | str starts-with "intermediate-not-branch")            { 3
    } else                                                                   { 1 }
    err-exit $msg $code
}

def strip-kind [verbose: bool] {
    let rows = $in | each {|r|
        if ($r.value | describe) =~ "^record" { $r | update value "" } else { $r }
    }
    if $verbose { $rows } else { $rows | reject kind }
}

def norm-path [raw: string] {
    ot-normalize-path $raw
}

def norm-path-segs [raw: string] {
    let clean = (norm-path $raw)
    if ($clean | is-empty) { [] } else { $clean | split row "/" }
}

def segs-path [segs: list] {
    if ($segs | is-empty) { "" } else { $segs | str join "/" }
}

# Canonical BFS walk over the store guided by pat v2 match/expand annotations.
# Returns rows as {key: string, value: string, kind: string} (relative key from stem,
# with trailing "/" for branches as supplied by ot-ls).
def lf-impl [dto: record, global: record, store: record] {
    # v2 cfg: no anchors in store key space; anchor_descend false.
    let cfg = {delim: "/", expr_delim: null, anchors: [], anchor_descend: false}
    let raw = if $dto.args.pat != null { $dto.args.pat } else { "" }

    # Plain root listings are one-level branch listings. Pattern walks below are
    # reserved for explicit pattern/filter requests; `sprig lf` must not flatten
    # the whole store into something that looks like top-level entries.
    let is_direct_root = ($raw == "" or $raw == "." or $raw == "./" or $raw == "/")
    if $is_direct_root {
        let raw_rows = (try { ot-ls $store } catch {|_| []})
            | each {|r| row-with-cat-lock $r $store null}
        let n = if $dto.flags.head != null { $dto.flags.head | into int } else { null }
        let limited_rows = if $n != null { $raw_rows | first $n } else { $raw_rows }
        let root_level = (ot-cat-lock-get "" $store).output
        if $global.format == "json" {
            print-lf-json "/" $root_level $limited_rows
            return
        }
        let display_rows = (rows-for-human $limited_rows $global.verbose)
        let root_label = (cat-lock-label-value "/" $root_level 1)
        let fmt_cfg = if $global.format != null { {format: $global.format} } else { {} }
        let $t = ($dto.flags | get --optional type)
        print (match $t {
            "table" => {
                $display_rows | rope table --columns {value: {weight: 1}} | render walk $fmt_cfg
            }
            "md" => {
                [{label: {key: $root_label}, children: ($limited_rows | each {|r| row-to-logical $r 2})}]
                | rope md
                | render walk $fmt_cfg
            }
            "tree" => {
                [{label: {key: $root_label}, children: ($limited_rows | each {|r| row-to-logical $r 2})}]
                | rope tree
                | render walk $fmt_cfg
            }
            _ => {
                [{label: {key: $root_label}, children: ($limited_rows | each {|r| row-to-logical $r})}]
                | rope md-table --columns {key: {justify: "left", weight: 2}, value: {justify: "left", weight: 4, clip: "rhs"}}
                | render walk $fmt_cfg
            }
        })
        return
    }

    let parsed = (pat parse $raw $cfg)
    let p = $parsed.scope
    let q = $parsed.expr

    # Synthesise a seed item record compatible with ot-ls output shape.
    # When stem is empty, we seed at the store root (always a branch).
    # When stem is non-empty, it is a concrete scope prefix and must exist.
    let stem = (pat stem $p)
    let seed_node = if ($stem | is-empty) { null } else { ot-get-node $stem $store }
    if (($stem | is-not-empty) and $seed_node == null) {
        error make {msg: $"not-found: '($stem)'"}
    }
    let seg_name = if ($stem | is-empty) { "" } else { $stem | split row "/" | last }
    let seed_item = if ($stem | is-empty) {
        {key: "", value: "", kind: "branch"}
    } else {
        if ($seed_node | describe) =~ "^record" {
            let desc_val = ($seed_node | get -o "" | default "" | into string)
            {key: $seg_name, value: $desc_val, kind: "branch"}
        } else {
            {key: $seg_name, value: ($seed_node | into string), kind: "leaf"}
        }
    }

    let seed_path = $stem
    let seed_is_leaf_descent = (($stem | is-not-empty) and $seed_item.kind == "leaf" and not (pat literal $p))
    if $seed_is_leaf_descent {
        if $global.format == "json" {
            print-lf-json $stem 0 []
        }
        return
    }
    mut frontier = [{path: $seed_path, item: $seed_item}]
    mut bfs_out = []
    while ($frontier | is-not-empty) {
        let r = (pat match $p $frontier)
        let emitted = ($r | where emit | each {|x| $x.record}
            | where {|rec| not (($rec.path | is-empty) and ($stem | is-empty))})
        $bfs_out = ($bfs_out ++ $emitted)
        $frontier = ($r | where expand | where {|x| $x.record.item.kind == "branch"} | each {|x|
            let abs_path = $x.record.path
            let children = if ($abs_path | is-empty) {
                try { ot-ls $store } catch {|_| []}
            } else {
                try { ot-ls $store $abs_path } catch {|_| []}
            }
            $children | each {|c|
                let seg = ($c.key | str trim --right --char "/")
                let child_abs = if ($abs_path | is-empty) { $seg } else { $"($abs_path)/($seg)" }
                {path: $child_abs, item: $c}
            }
        } | flatten)
    }

    let scope_out = if (pat any $q) {
        $bfs_out
    } else {
        pat filter $q $bfs_out --value {|r| $r.item.value | into string}
            | where emit | each {|x| $x.record}
    }

    let raw_matched = $scope_out | each {|rec|
        let is_seed = ($rec.path == $stem)
        let display_key = if $is_seed {
            if ($stem | is-empty) { "/" } else { $stem | split row "/" | last }
        } else {
            $rec.item.key
        }
        let display_val = if ($rec.item.value | describe) =~ "^record" { "" } else { $rec.item.value | into string }
        let base_row = {key: $display_key, value: $display_val, kind: $rec.item.kind, _abs_path: $rec.path}
        row-with-cat-lock $base_row $store $rec.path
    }

    let is_deep = (not (pat any $p)) and (not (pat literal $p)) and (
        $raw_matched | any {|r|
            let rel = if ($stem | is-empty) { $r._abs_path } else if ($r._abs_path | str starts-with $"($stem)/") {
                $r._abs_path | str replace $"($stem)/" ""
            } else { $r._abs_path }
            $rel | str contains "/"
        }
    )

    let n = if $dto.flags.head != null { $dto.flags.head | into int } else { null }
    let limited_raw = if $n != null { $raw_matched | first $n } else { $raw_matched }
    let display_rows = (rows-for-human $limited_raw $global.verbose)

    let fmt_cfg = if $global.format != null { {format: $global.format} } else { {} }
    let $t = ($dto.flags | get --optional type)

    let is_any     = (pat any $p)
    let is_literal = (pat literal $p)
    let is_root_shallow = (not $is_deep) and (not $is_any) and (not $is_literal) and ($stem | is-empty)
    let is_scope_listing = ($raw | str ends-with "/") and ($stem | is-not-empty) and (not $is_deep)
    let scope_label = if ($stem | is-empty) { "/" } else { $stem }
    let scope_lock_path = if $scope_label == "/" { "" } else { $scope_label }
    let scope_lock = (ot-cat-lock-get $scope_lock_path $store).output
    let scope_label_rstr = (cat-lock-label-value $scope_label $scope_lock 1)

    let make_group_records = {
        $limited_raw | group-by {|r|
            $r._abs_path | split row "/" | drop | str join "/"
        } | transpose grp_key grp_rows | each {|g|
            let group_scope = if ($g.grp_key | is-empty) { "/" } else { $g.grp_key }
            let group_lock_path = if $group_scope == "/" { "" } else { $group_scope }
            let group_level = (ot-cat-lock-get $group_lock_path $store).output
            {scope: $group_scope, cat_lock: $group_level, rows: $g.grp_rows}
        }
    }

    if $global.format == "json" {
        if $is_deep {
            print-lf-json $scope_label $scope_lock [] (do $make_group_records)
        } else {
            let json_scope = if $is_any or $is_root_shallow { "/" } else { $scope_label }
            let json_lock_path = if $json_scope == "/" { "" } else { $json_scope }
            print-lf-json $json_scope (ot-cat-lock-get $json_lock_path $store).output $limited_raw
        }
        return
    }

    let make_groups = {
        do $make_group_records | each {|g|
            let label = (cat-lock-label-value $g.scope $g.cat_lock 1)
            {label: {key: $label}, children: ($g.rows | each {|r| row-to-logical $r})}
        }
    }

    print (match $t {
        "table" => {
            $display_rows | rope table --columns {value: {weight: 1}} | render walk $fmt_cfg
        }
        "md" => {
            let logical = if $is_deep {
                do $make_groups
            } else if $is_any or $is_root_shallow {
                [{label: {key: (cat-lock-label-value "/" (ot-cat-lock-get "" $store).output 1)}, children: ($limited_raw | each {|r| row-to-logical $r 2})}]
            } else if $is_scope_listing {
                [{label: {key: $scope_label_rstr}, children: ($limited_raw | each {|r| row-to-logical $r 2})}]
            } else {
                $limited_raw | each {|r| row-to-logical $r 1}
            }
            $logical | rope md | render walk $fmt_cfg
        }
        "tree" => {
            let logical = if $is_deep {
                do $make_groups
            } else if $is_any or $is_root_shallow {
                [{label: {key: (cat-lock-label-value "/" (ot-cat-lock-get "" $store).output 1)}, children: ($limited_raw | each {|r| row-to-logical $r 2})}]
            } else if $is_scope_listing {
                [{label: {key: $scope_label_rstr}, children: ($limited_raw | each {|r| row-to-logical $r 2})}]
            } else {
                $limited_raw | each {|r| row-to-logical $r 1}
            }
            $logical | rope tree | render walk $fmt_cfg
        }
        _ => {
            if $is_any or $is_root_shallow {
                [{label: {key: (cat-lock-label-value "/" (ot-cat-lock-get "" $store).output 1)}, children: ($limited_raw | each {|r| row-to-logical $r})}]
                | rope md-table --columns {key: {justify: "left", weight: 2}, value: {justify: "left", weight: 4, clip: "rhs"}}
                | render walk $fmt_cfg
            } else if $is_deep {
                do $make_groups
                | rope md-table --columns {key: {justify: "left", weight: 2}, value: {justify: "left", weight: 4, clip: "rhs"}}
                | render walk $fmt_cfg
            } else if $is_scope_listing {
                [{label: {key: $scope_label_rstr}, children: ($limited_raw | each {|r| row-to-logical $r})}]
                | rope md-table --columns {key: {justify: "left", weight: 2}, value: {justify: "left", weight: 4, clip: "rhs"}}
                | render walk $fmt_cfg
            } else {
                $display_rows | rope table --columns {value: {weight: 1}} | render walk $fmt_cfg
            }
        }
    })
}

def cat-depth-arg [dto: record] {
    let raw = ($dto.flags | get --optional depth)
    if $raw == null { return null }
    let n = ($raw | into int)
    if $n < 1 {
        error make {msg: $"invalid-depth: depth must be >= 1, got ($n)"}
    }
    $n
}

def cat-impl [dto: record, global: record, store: record] {
    let path = if $dto.args.path != null { norm-path $dto.args.path } else { null }
    let max_lock = (ot-cat-lock-max ($path | default "") $store).output
    let force = ($dto.flags | get --optional force | default 0)
    if $force < $max_lock {
        error make {msg: $"cat-locked: requested force ($force) is below cat lock level ($max_lock)"}
    }
    let max_depth = (cat-depth-arg $dto)
    let node = (ot-cat $store $path)
    # Build logical-node tree from the store node, then render via rope md + render walk.
    let logical = if (($node | describe) =~ "^record") {
        if $path != null {
            # Scoped cat: fold the branch rooted at path as a single logical-node tree.
            let key = ($path | split row "/" | last)
            [(fold-to-spec $key $node 1 $path $store $max_depth)]
        } else {
            # Full-store cat: each top-level key becomes its own logical-node tree.
            $node | transpose k v | where k != "" | each {|r| fold-to-spec $r.k $r.v 1 $r.k $store $max_depth}
        }
    } else {
        # Scalar leaf: wrap in a single logical-node so rope md can render it.
        let leaf_key = ($path | default "value" | split row "/" | last)
        let spec = {label: {key: $leaf_key}, fields: {}, children: []}
        let body = ($node | into string)
        [ (if ($body | str length) > 0 { $spec | insert body $body } else { $spec }) ]
    }
    let fmt_cfg = if $global.format != null { {format: $global.format} } else { {} }
    print ($logical | rope md | render walk $fmt_cfg)
}

def cat-lock-impl [dto: record, global: record, store: record] {
    let path = (norm-path $dto.args.path)
    let level_arg = $dto.args.level
    let clear = ($dto.flags | get --optional clear | default false)
    if $clear and $level_arg != null {
        error make {msg: "cat-lock: --clear cannot be combined with a level"}
    }
    if $clear {
        return (ot-cat-lock-clear $path $store).store
    }
    if $level_arg == null {
        print ((ot-cat-lock-get $path $store).output)
        return $store
    }
    let level = ($level_arg | into int)
    (ot-cat-lock-set $path $level $store).store
}

# ── status ───────────────────────────────────────────────────────────────────

def status-store-size [] {
    let path = (store-path)
    if not ($path | path exists) { return 0 }
    (ls -l $path | get size | first | into int)
}

def status-store-memory-size [store: record] {
    $store | to json --indent 2 | into binary | bytes length
}

def status-json-byte-size [node: any] {
    ($node | to json --indent 0 | into binary | bytes length)
}

# Top-level roots visible via ot-ls (excludes "_"-prefixed roots like _trash/_sprig).
def status-top-roots [store: record] {
    try { ot-ls $store } catch {|_| []}
}

def status-root-report [store: record] {
    (status-top-roots $store) | each {|r|
        let key = ($r.key | str trim --right --char "/")
        let is_branch = ($r.kind == "branch")
        let count = if $is_branch { (try { ot-ls $store $key | length } catch {|_| 0}) } else { 0 }
        let lock = (ot-cat-lock-get $key $store).output
        {root: $key, kind: $r.kind, entries: $count, cat_lock: $lock}
    }
}

# ops/<name>/source/{imported-at,path}, templates/source/{imported-at,path},
# guides/<name>/source/{imported-at,path}: compare each against the mtime of
# the source file (source/path, relative to --sources dir).
def status-catalog-entries [store: record] {
    let ops_entries = (try {
        ot-ls $store "ops" | where kind == "branch" | each {|r|
            let name = ($r.key | str trim --right --char "/")
            {dest: $"ops/($name)", source_node: $"ops/($name)/source"}
        }
    } catch {|_| []})
    let templates_entry = (try {
        ot-get-node "templates/source" $store | if ($in != null) { [{dest: "templates", source_node: "templates/source"}] } else { [] }
    } catch {|_| []})
    let guides_entries = (try {
        ot-ls $store "guides" | where kind == "branch" | each {|r|
            let name = ($r.key | str trim --right --char "/")
            {dest: $"guides/($name)", source_node: $"guides/($name)/source"}
        }
    } catch {|_| []})
    $ops_entries ++ $templates_entry ++ $guides_entries
}

def status-catalog-drift [store: record, sources_dir: string] {
    (status-catalog-entries $store) | each {|e|
        let src_node = (try { ot-get-node $e.source_node $store } catch {|_| null})
        if $src_node == null or not (($src_node | describe) =~ "^record") { return null }
        let imported_at_raw = ($src_node | get --optional "imported-at" | default null)
        let rel_path = ($src_node | get --optional "path" | default null)
        if $imported_at_raw == null or $rel_path == null { return null }
        let imported_at = (try { $imported_at_raw | into datetime } catch {|_| null})
        let src_file = ($sources_dir | path join $rel_path)
        if not ($src_file | path exists) {
            return {dest: $e.dest, source_path: $rel_path, status: "source-missing", imported_at: $imported_at_raw, source_mtime: null}
        }
        let mtime = (ls -l $src_file | get modified | first)
        if $imported_at == null {
            return {dest: $e.dest, source_path: $rel_path, status: "imported-at-unparseable", imported_at: $imported_at_raw, source_mtime: ($mtime | into string)}
        }
        let drifted = ($mtime > $imported_at)
        {
            dest: $e.dest
            source_path: $rel_path
            status: (if $drifted { "stale" } else { "current" })
            imported_at: $imported_at_raw
            source_mtime: ($mtime | format date "%Y-%m-%dT%H:%M:%SZ")
        }
    } | where {|x| $x != null}
}

def status-report [dto: record, store: record, use_memory_size: bool] {
    let total_size = if $use_memory_size { status-store-memory-size $store } else { status-store-size }
    let trash_node = (try { ot-get-node "_trash" $store } catch {|_| null})
    let trash_size = if $trash_node == null { 0 } else { status-json-byte-size $trash_node }
    let trash_ratio = if $total_size == 0 { 0.0 } else { ($trash_size | into float) / ($total_size | into float) }

    let report = {
        store_path: (store-path)
        store_size_bytes: $total_size
        trash_size_bytes: $trash_size
        trash_ratio: $trash_ratio
        roots: (status-root-report $store)
    }

    let sources_dir = ($dto.flags | get --optional sources)
    if $sources_dir != null {
        $report | insert catalog_drift (status-catalog-drift $store $sources_dir)
    } else {
        $report
    }
}

def status-report-to-logical [report: record] {
    let summary_fields = {
        store_path: $report.store_path
        store_size_bytes: ($report.store_size_bytes | into string)
        trash_size_bytes: ($report.trash_size_bytes | into string)
        trash_ratio: ($report.trash_ratio * 100 | math round --precision 2 | into string | $"($in)%")
    }
    let summary_node = {label: {key: "store"}, fields: $summary_fields, children: []}

    let root_rows = ($report.roots | each {|r|
        {label: {key: $r.root}, fields: {kind: $r.kind, entries: ($r.entries | into string), cat_lock: ($r.cat_lock | into string)}}
    })
    let roots_node = {label: {key: "roots"}, fields: {}, children: $root_rows}

    let base = [$summary_node, $roots_node]
    if ("catalog_drift" in ($report | columns)) {
        let drift_rows = ($report.catalog_drift | each {|d|
            {label: {key: $d.dest}, fields: {status: $d.status, source_path: $d.source_path, imported_at: ($d.imported_at | default ""), source_mtime: ($d.source_mtime | default "")}}
        })
        $base ++ [{label: {key: "catalog-drift"}, fields: {}, children: $drift_rows}]
    } else {
        $base
    }
}

def status-impl [dto: record, global: record, store: record, use_memory_size: bool] {
    let report = (status-report $dto $store $use_memory_size)
    if $global.format == "json" {
        print ($report | to json --indent 2)
        return
    }
    let fmt_cfg = if $global.format != null { {format: $global.format} } else { {} }
    print ((status-report-to-logical $report) | rope md | render walk $fmt_cfg)
}

def apply-command-lock-level [dto: record, store: record, target: string] {
    let raw_level = ($dto.flags | get --optional "lock-level")
    if $raw_level == null {
        return $store
    }

    let raw_level = ($raw_level | into string)
    if not ($raw_level in ["0" "1" "2"]) {
        error make {msg: $"invalid-cat-lock-level: ($raw_level)"}
    }
    let level = ($raw_level | into int)
    let target = if $target == "/" or $target == "." {
        ""
    } else {
        norm-path $target
    }
    let node = if ($target | is-empty) {
        $store
    } else {
        ot-get-node $target $store
    }
    if $node == null {
        error make {msg: $"not-found: '($target)'"}
    }
    if not (($node | describe) =~ "^record") {
        error make {msg: $"type-mismatch: '($target)' is not a branch; --lock-level requires a branch"}
    }

    if $level == 0 {
        (ot-cat-lock-clear $target $store).store
    } else {
        (ot-cat-lock-set $target $level $store).store
    }
}

# ── SPRIG_WRITE_SCOPE guard ──────────────────────────────────────────────────
#
# When $env.SPRIG_WRITE_SCOPE is set (colon-separated store-path prefixes),
# every mutating command's target path(s) must fall under at least one allowed
# prefix. Reads are unrestricted; this guard is never consulted for read-only
# dispatch. Absent the env var, behavior is unchanged (guard is a no-op).

# Parse SPRIG_WRITE_SCOPE into a list of normalized prefix strings ("" = whole store).
def write-scope-prefixes [] {
    let raw = ($env | get --optional SPRIG_WRITE_SCOPE | default "")
    if ($raw | is-empty) { return null }
    $raw | split row ":" | each {|p| norm-path $p}
}

# True when path (a normalized store path, "" = root) is under prefix (also normalized, "" = root).
def path-under-prefix [path: string, prefix: string] {
    if ($prefix | is-empty) { return true }
    if $path == $prefix { return true }
    $path | str starts-with $"($prefix)/"
}

def path-in-scopes [path: string, prefixes: list] {
    let clean = (norm-path ($path | default ""))
    $prefixes | any {|p| path-under-prefix $clean $p}
}

# Resolve the mv/cp destination target path for scope-checking, matching the
# same final-key resolution mv-impl/cp-impl use so the guard checks the actual
# write location, not the raw dst token.
def write-scope-mv-cp-target [dto: record, store: record, cp_store_check: bool] {
    let src = (norm-path $dto.args.src)
    let dst = $dto.args.dst
    try {
        resolve-mv-cp-final-key $src $dst $store $cp_store_check
    } catch {|_|
        # Resolution errors (e.g. dst container missing) are the impl's concern;
        # fall back to the raw dst token so the guard still has something to check.
        norm-path $dst
    }
}

# Compute the list of target paths a mutating dto will write to, for scope
# validation. Returns a list of normalized store paths ("" = root).
def write-scope-targets [dto: record, store: record] {
    match $dto.command {
        "md" => {
            let raw = ($dto.args | get --optional key | default "")
            let stripped = ($raw | str replace --regex '^\^' '')
            [(norm-path $stripped)]
        }
        "prop" => {
            let token = ($dto.args | get --optional token | default "")
            let eq_idx = ($token | str index-of "=")
            if $eq_idx >= 0 {
                let lhs = ($token | str substring 0..<$eq_idx | str replace --regex '^\^' '')
                [(norm-path $lhs)]
            } else { [] }
        }
        "mv" => {
            [
                (norm-path $dto.args.src)
                (write-scope-mv-cp-target $dto $store false)
            ]
        }
        "cp" => {
            [
                (norm-path $dto.args.src)
                (write-scope-mv-cp-target $dto $store true)
            ]
        }
        "rm" => {
            [(norm-path $dto.args.path)]
        }
        "cat-lock" => {
            [(norm-path $dto.args.path)]
        }
        _ => []
    }
}

# Validate one dto against the configured write scopes. No-op when
# SPRIG_WRITE_SCOPE is unset. Raises write-scope-denied on violation, naming
# the offending path and the allowed scopes — callers must not have mutated
# the store yet when this runs.
def check-write-scope [dto: record, store: record] {
    if not (dto-mutates $dto) { return }
    let prefixes = (write-scope-prefixes)
    if $prefixes == null { return }
    let targets = (write-scope-targets $dto $store)
    for t in $targets {
        if not (path-in-scopes $t $prefixes) {
            let shown = if ($t | is-empty) { "/" } else { $t }
            let scopes_shown = ($prefixes | each {|p| if ($p | is-empty) { "/" } else { $p }} | str join ":")
            error make {msg: $"write-scope-denied: '($shown)' is outside SPRIG_WRITE_SCOPE \(allowed: ($scopes_shown)\)"}
        }
    }
}

def check-chain-write-scope [chain: list, store: record] {
    for dto in $chain { check-write-scope $dto $store }
}

def trash-dst-template [raw: string] {
    let clean = (norm-path $raw)
    let name = ($clean | split row "/" | last)
    $"_trash/($name)-@"
}

def is-trash-path [raw: string] {
    let p = (norm-path $raw)
    ($p == "_trash") or ($p | str starts-with "_trash/")
}

def rm-impl [dto: record, global: record, store: record] {
    let raw = $dto.args.path
    if (is-trash-path $raw) {
        return (ot-rm $raw $store).store
    }

    let branch_requested = ($raw | str ends-with "/")
    let src = (norm-path $raw)
    let node = (ot-get-node $src $store)
    if $node == null {
        error make {msg: $"not-found: '($src)'"}
    }
    let is_branch = (($node | describe) =~ "^record")
    if $is_branch and not $branch_requested {
        error make {msg: $"type-mismatch: '($src | split row '/' | last)' is a branch; use trailing slash to remove branch"}
    }
    if (not $is_branch) and $branch_requested {
        error make {msg: $"type-mismatch: '($src | split row '/' | last)' is not a branch"}
    }

    let dst = ($dto.args | get --optional trash_dst | default (trash-dst-template $raw))
    let store_with_trash = (ot-ensure-branch "_trash" $store).store
    (ot-mv $src $dst $store_with_trash).store
}

# Compute the final resolved destination key for mv/cp's ten dst forms.
# Shared by mv-impl, cp-impl, and the write-scope guard so all three agree on
# "the actual destination path" without duplicating the resolution logic.
# --cp-store-check: when dst has no trailing slash/caret, cp additionally
# consults the store to disambiguate exact-copy vs into-container (mv has no
# such ambiguity: no trailing slash/caret is always exact-relocate).
def resolve-mv-cp-final-key [src: string, dst: string, store: record, cp_store_check: bool] {
    let src_segs = (norm-path-segs $src)
    let src_final = ($src_segs | last)
    let src_parent_segs = ($src_segs | drop)
    let dst_path = if ($dst | str starts-with "/") {
        $dst | str replace --regex '^/+' ''
    } else {
        $dst
    }
    let dst_trailing_slash = ($dst_path | str ends-with "/")
    let dst_clean = ($dst_path | str trim --right --char "/")
    let dst_raw_segs = if ($dst_clean | is-empty) { [] } else { $dst_clean | split row "/" }
    let dst_last_has_caret = (not ($dst_raw_segs | is-empty)) and (($dst_raw_segs | last) | str contains "^")
    let dst_caret_left = if $dst_last_has_caret {
        $dst_raw_segs | last | split row "^" | first
    } else { "" }
    let dst_caret_right = if $dst_last_has_caret {
        let parts = ($dst_raw_segs | last | split row "^")
        if ($parts | length) > 1 { $parts | skip 1 | str join "^" } else { "" }
    } else { "" }
    let dst_bare_caret = $dst_last_has_caret and ($dst_raw_segs | length) == 1 and ($dst_caret_left != "..")
    let dst_norm_segs = if $dst_last_has_caret {
        if ($dst_caret_left | is-empty) {
            $dst_raw_segs | drop
        } else {
            ($dst_raw_segs | drop) | append $dst_caret_left
        }
    } else {
        $dst_raw_segs
    }
    let dst_has_dotdot = ($dst_norm_segs | any {|seg| $seg == ".."})
    let dst_resolved_plain = if $dst_has_dotdot {
        norm-path-segs (segs-path ($src_parent_segs | append $dst_norm_segs))
    } else {
        norm-path-segs (segs-path $dst_norm_segs)
    }
    let dst_resolved_segs = if $dst_last_has_caret {
        if ($dst_caret_left | is-empty) {
            $dst_resolved_plain | append $"^($dst_caret_right)"
        } else {
            if ($dst_resolved_plain | is-empty) {
                [$"($dst_caret_left)^($dst_caret_right)"]
            } else {
                let last_seg = ($dst_resolved_plain | last)
                ($dst_resolved_plain | drop) | append $"($last_seg)^($dst_caret_right)"
            }
        }
    } else {
        $dst_resolved_plain
    }

    let dst_last = if ($dst_resolved_segs | is-empty) { "" } else { $dst_resolved_segs | last }
    if ($dst_last | str contains "^") {
        let dst_container_segs = ($dst_resolved_segs | drop)
        let split_parts = ($dst_last | split row "^")
        let result_key_raw = ($split_parts | first)
        let result_key = if ($result_key_raw | is-empty) { $src_final } else { $result_key_raw }
        let resolved_container_segs = if $cp_store_check {
            if ($dst_container_segs | is-empty) { $src_parent_segs } else { $dst_container_segs }
        } else {
            if $dst_bare_caret { $src_parent_segs } else { $dst_container_segs }
        }
        return (segs-path ($resolved_container_segs | append $result_key))
    }

    if not $dst_trailing_slash and not $dst_has_dotdot {
        if $cp_store_check {
            let dst_node = (ot-get-node (segs-path $dst_resolved_segs) $store)
            if (($dst_node | describe) =~ "^record") {
                return (segs-path ($dst_resolved_segs | append $src_final))
            }
        }
        return (segs-path $dst_resolved_segs)
    }

    segs-path ($dst_resolved_segs | append $src_final)
}

def mv-impl [dto: record, global: record, store: record] {
    let src = (norm-path $dto.args.src)
    let dst = $dto.args.dst
    let final_key = (resolve-mv-cp-final-key $src $dst $store false)
    let result = (ot-mv $src $dst $store)
    let final_store = (apply-command-lock-level $dto $result.store $final_key)
    print $"---\n($final_key)"
    $final_store
}

def cp-impl [dto: record, global: record, store: record] {
    let src = (norm-path $dto.args.src)
    let dst = $dto.args.dst
    let final_key = (resolve-mv-cp-final-key $src $dst $store true)
    let result = (ot-cp $src $dst $store)
    let final_store = (apply-command-lock-level $dto $result.store $final_key)
    print $"---\n($final_key)"
    $final_store
}

def md-impl [dto: record, global: record, store: record, stdin: any] {
  let key_raw = $dto.args.key
  let lifo = ($key_raw | str starts-with "^")
  let key = (if $lifo { $key_raw | str replace --regex '^\^' '' } else { $key_raw }) | str trim --right --char "/"
  let key = if ($key == "." or $key == "./" or $key == "/") {
    ""
  } else if ($key | str starts-with "./") {
    $key | str replace --regex '^\./+' ''
  } else {
    $key
  }

  let display_key = if ($key | is-empty) {
    let raw_display = (if $lifo { $key_raw | str replace --regex '^\^' '' } else { $key_raw }) | str trim --right --char "/"
    if $raw_display == "/" { "/" } else { "." }
  } else {
    $key
  }

  # -k flag: explicit branch key override for the H1 heading
  let key_override = ($dto.flags | get --optional key)

  # preamble: text before first heading becomes key own value
  let sections = ($stdin | sections)
  let first_line = ($sections | if ($in | is-empty) { null } else { first | get line })
  let preamble = if $first_line != null and $first_line > 1 {
    $stdin | lines | first ($first_line - 1) | str join "\n" | str trim
  } else { "" }

  # stack-based depth normalization: pop while top.raw_level >= current level, push current
  # effective depth = stack length; path = key + "/" + stack slugs joined by "/"
  mut stack = []   # list of {raw_level: int, slug: string}
  mut writes = []  # list of {path: string, value: string}

  if ($preamble | is-not-empty) and ($key | is-not-empty) {
    $writes = ($writes | append {path: $key, value: $preamble, ensure_branch: false})
  }

  # When -k is provided and the first section is H1, override its slug with the supplied key.
  # H1 body text still becomes the branch description (content). All other levels unaffected.
  let sections = if $key_override != null {
    let first_is_h1 = ($sections | if ($in | is-empty) { false } else { first | get level | $in == 1 })
    if $first_is_h1 {
      let rest = ($sections | skip 1)
      let h1 = ($sections | first | upsert heading $key_override)
      [$h1] ++ $rest
    } else { $sections }
  } else { $sections }

  for sec in $sections {
    $stack = ($stack | where raw_level < $sec.level)
    let slug = ($sec.heading | str downcase | str replace -a -r '[^a-z0-9\s-]' '' | str replace -a -r '\s+' '-' | str trim --char "-")
    $stack = ($stack | append {raw_level: $sec.level, slug: $slug})
    let path_parts = if ($key | is-empty) { $stack | get slug } else { [$key] ++ ($stack | get slug) }
    let path = ($path_parts | str join "/")
    let empty_heading = (($sec.content | str trim) | is-empty)
    $writes = ($writes | append {path: $path, value: $sec.content, ensure_branch: $empty_heading})
  }

  # Non-destructive merge: md may create new keys and fill empty values, but may
  # not replace an existing non-empty value with a different one. A real collision
  # (both sides non-empty and differing) aborts the whole import.
  let final_store = $writes | reduce --fold $store {|w s|
    let ensure_branch = ($w | get --optional ensure_branch | default false)
    let s1 = if $ensure_branch { (ot-ensure-branch $w.path $s).store } else { $s }
    let node = (ot-get-node $w.path $s1)
    let existing = (
      if $node == null { "" } else if (($node | describe) =~ "^record") {
        $node | transpose k v | where k == "" | if ($in | is-empty) { "" } else { first | get v }
      } else { $node | into string }
    )
    let ev = ($existing | str trim)
    let iv = ($w.value | str trim)
    if ($ev | is-not-empty) and ($iv | is-not-empty) and ($ev != $iv) {
      error make {msg: $"md-overwrite-blocked: '($w.path)' already holds a value; sprig md cannot replace existing key content. Clear the key first, or import only new keys / empty-valued keys."}
    }
    if ($iv | is-empty) { $s1 } else { (ot-set $w.path $w.value $s1).store }
  }

  let final_store = if $lifo and ($key | is-not-empty) {
    let mv_dst = if ($key | str contains "/") {
        $"($key | split row '/' | drop | str join '/')/^"
    } else { "^" }
    (ot-mv $key $mv_dst $final_store).store
  } else { $final_store }

  let final_store = (apply-command-lock-level $dto $final_store $key)
  print $"---\n($display_key)"
  $final_store
}


# Handles `sprig path=value` (set) and `sprig path` (read).
# args.nu routes here when the first token doesn't match a named command.
def prop-impl [dto: record, global: record, store: record, stdin: any] {
    let token = $dto.args.token
    let eq_idx = ($token | str index-of "=")
    if $eq_idx >= 0 {
        let path  = ($token | str substring 0..<$eq_idx)
        let raw   = ($token | str substring ($eq_idx + 1)..)
        let value = if $raw == "-" { $stdin } else { $raw }
        let result = (ot-set $path $value $store)
        let display_path = ($path | split row "/" | each {|s| $s | str replace --regex '^\^' ''} | str join "/")
        let final_store = (apply-command-lock-level $dto $result.store $display_path)
        print $"---\n($display_path)"
        $final_store
    } else {
        if (($dto.flags | get --optional "lock-level") != null) {
            error make {msg: "cat-lock-level: --lock-level requires prop set form"}
        }
        let result = (ot-get $token $store).output
        if ($result | describe | str starts-with "list") {
            print (lf-render ($result | strip-kind $global.verbose) $global.format)
        } else {
            print $result
        }
        $store
    }
}

# Read-only chains render from a lock-free snapshot. Any mutating command keeps
# the whole chain under one exclusive transaction so reads observe prior writes.
def dto-mutates [dto: record] {
    match $dto.command {
        "lf" => false
        "cat" => false
        "status" => false
        "cat-lock" => {
            (($dto.flags | get --optional clear | default false) == true) or (($dto.args | get --optional level | default null) != null)
        }
        "prop" => {
            let token = ($dto.args | get --optional token | default "")
            ($token | str index-of "=") >= 0
        }
        _ => true
    }
}

def chain-mutates [chain: list] {
    $chain | any {|dto| dto-mutates $dto}
}

def at-target-for-dto [dto: record] {
    match $dto.command {
        "prop" => {
            let token = ($dto.args | get --optional token | default "")
            let eq_idx = ($token | str index-of "=")
            if $eq_idx >= 0 { $token | str substring 0..<$eq_idx } else { null }
        }
        "md" => { $dto.args.key }
        "mv" => { $dto.args.dst }
        "cp" => { $dto.args.dst }
        "rm" => {
            let raw = $dto.args.path
            if (is-trash-path $raw) { null } else { trash-dst-template $raw }
        }
        _ => null
    }
}

def at-probe-path [target: string] {
    let clean = ($target | str trim --right --char "/")
    let segs = ($clean | split row "/")
    if ($segs | is-empty) { return $clean }
    let last = ($segs | last)
    let last = if ($last | str starts-with "^") { $last | str replace --regex '^\^' '' } else { $last }
    let last = if ($last | str contains "^") { $last | split row "^" | first } else { $last }
    let normalized = ($segs | drop) | append $last
    $normalized | str join "/"
}

def choose-at-key [targets: list, store: record] {
    let target = ($targets | where {|t| $t != null and ($t | str contains "@") } | first)
    let ts = (date now | format date "%y%m%d-%H%M%S")
    mut candidate = $ts
    mut n = 1
    while (ot-get-node (at-probe-path ($target | str replace --all "@" $candidate)) $store) != null {
        $candidate = $"($ts)-($n)"
        $n = $n + 1
    }
    $candidate
}

def expand-dto-at-placeholders [dto: record, at_key: string] {
    match $dto.command {
        "prop" => {
            let token = $dto.args.token
            let eq_idx = ($token | str index-of "=")
            if $eq_idx >= 0 {
                let lhs = ($token | str substring 0..<$eq_idx | str replace --all "@" $at_key)
                let rhs = ($token | str substring ($eq_idx + 1)..)
                $dto | upsert args ($dto.args | upsert token $"($lhs)=($rhs)")
            } else { $dto }
        }
        "md" => { $dto | upsert args ($dto.args | upsert key ($dto.args.key | str replace --all "@" $at_key)) }
        "mv" => { $dto | upsert args ($dto.args | upsert dst ($dto.args.dst | str replace --all "@" $at_key)) }
        "cp" => { $dto | upsert args ($dto.args | upsert dst ($dto.args.dst | str replace --all "@" $at_key)) }
        "rm" => {
            let target = (at-target-for-dto $dto)
            if $target == null { $dto } else { $dto | upsert args ($dto.args | upsert trash_dst ($target | str replace --all "@" $at_key)) }
        }
        _ => $dto
    }
}

def expand-chain-at-placeholders [chain: list, store: record] {
    let targets = ($chain | each {|dto| at-target-for-dto $dto})
    if not ($targets | any {|t| $t != null and ($t | str contains "@")}) {
        return $chain
    }
    let at_key = (choose-at-key $targets $store)
    $chain | each {|dto| expand-dto-at-placeholders $dto $at_key}
}

def execute-chain [chain: list, global: record, store: record, stdin: any] {
    let final = ($chain | reduce --fold {store: $store, dirty: false} {|dto state|
        let store = $state.store
        match $dto.command {
            "lf"       => { lf-impl       $dto $global $store; $state }
            "cat"      => { cat-impl      $dto $global $store; $state }
            "cat-lock" => {
                let next = (cat-lock-impl $dto $global $store)
                {store: $next, dirty: ($state.dirty or (dto-mutates $dto))}
            }
            "rm"       => { {store: (rm-impl $dto $global $store), dirty: true} }
            "mv"       => { {store: (mv-impl $dto $global $store), dirty: true} }
            "cp"       => { {store: (cp-impl $dto $global $store), dirty: true} }
            "md"       => { {store: (md-impl $dto $global $store $stdin), dirty: true} }
            "prop"     => {
                let next = (prop-impl $dto $global $store $stdin)
                {store: $next, dirty: ($state.dirty or (dto-mutates $dto))}
            }
            "status"   => { status-impl $dto $global $store $state.dirty; $state }
        }
    })
    $final.store
}

# Direct-invocation entry point: `nu sprig.nu arg1 arg2 …`
# --wrapped passes all tokens including --flags into $rest as raw strings so args.nu
# receives the unmodified token stream before any flag interception.
def --wrapped main [...rest: string] {
    run-sprig $rest
}

# Core entry point — accepts the full raw argv list.
# Called by def main (direct nu invocation) and by the bash wrapper (bin/sprig invocation).
# The bash wrapper serialises shell $@ into a Nu list literal before calling this def,
# so args.nu receives the unmodified token stream and can strip global flags from any
# position before split-chain runs.
export def run-sprig [argv: list<string>] {
    let spec   = (sprig-spec)
    let global = args parse-global $spec $argv
    let rest   = args strip-global $spec $argv

    let _d = ($global.debug | into int)
    let _level = if $_d == 1 { "info" } else if $_d == 2 { "debug" } else if $_d >= 3 { "trace" } else { "" }
    let _level = if ($global | get log_level? | default "" | is-not-empty) { $global.log_level } else { $_level }
    if ($_level | is-not-empty) { $env.NU_LOG_LEVEL = $_level }

    let needs_stdin = ($rest | any {|t| $t | str contains "=-"}) or ($rest | any {|t| $t == "md"})
    let stdin = if $needs_stdin { open --raw /dev/stdin } else { "" }

    let fmt_cfg = if $global.format != null { {format: $global.format} } else { {} }
    let help_requested = ($argv | any {|t| $t == "--help" or $t == "-h"})
    if ($rest | is-empty) {
        print (args usage $spec $fmt_cfg)
        return
    }
    if $help_requested {
        let first = ($rest | first)
        let command_names = ($spec | get commands? | default [] | get name)
        if ($first in $command_names) {
            print (args cmd-help $spec $first $fmt_cfg)
        } else {
            print (args usage $spec $fmt_cfg)
        }
        return
    }
    try {
        let chain = (args parse-chain $spec $rest)
        if (chain-mutates $chain) {
            store-transaction {
                let store = store-load
                let expanded_chain = (expand-chain-at-placeholders $chain $store)
                check-chain-write-scope $expanded_chain $store
                let final_store = (execute-chain $expanded_chain $global $store $stdin)
                store-save $final_store
            }
        } else {
            let store = store-load
            execute-chain $chain $global $store $stdin | ignore
        }
    } catch {|e|
        map-err $e
    }
}
