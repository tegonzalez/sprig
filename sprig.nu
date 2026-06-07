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
        description:      "Ephemeral hierarchical key-value store for multi-agent AI workflows"
        fallback_command: "prop"
        global_flags: [
            {name: format,  short: f, value: "fmt",                  description: "Output format: rich | utf8 | plain | text | json  (default: rich on TTY, text otherwise)"}
            {name: verbose, short: v, bool: true,                     description: "Show all columns including kind"}
            {name: debug,   short: d, value: "N",   default: "0",    description: "Log verbosity: 1=info 2=debug 3=trace  (default: 0=warn)"}
        ]
        commands: [
            {name: "lf",   args: ["pat?"], flags: [{name: head, short: n, value: "n", description: "Limit output to first N rows"}, {name: type, short: t, default: "md-table", description: "Render type: md-table | table | md | tree (default: md-table)"}], description: "List or filter store entries; trailing / descends one level and groups children per matched parent; :expr post-filters by value"}
            {name: "cat",  args: ["path?"], flags: [{name: force, short: F, bool: true, counted: true, description: "Force cat through lock level 1 (-F, --force) or level 2 (-FF)"}], description: "Render subtree as markdown"}
            {name: "cat-lock", args: ["path", "level?"], flags: [{name: clear, bool: true, description: "Clear cat lock"}], description: "Display, set, or clear cat lock level 0 | 1 | 2"}
            {name: "rm",   args: ["path"],       description: "Move to _trash (branch: trailing slash)"}
            {name: "mv",   args: ["src", "dst"], flags: [{name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on destination branch (0 clears)"}], description: "Move src. dst/ moves into existing container (src basename); dst (no slash) exact-relocates to that path (parent must exist, target must not); [newname]^[anchor] on last segment renames and positions"}
            {name: "cp",   args: ["src", "dst"], flags: [{name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on destination branch (0 clears)"}], description: "Copy src. dst/ copies into existing container (src basename); dst (no slash) exact-copies to that path (parent must exist, target must not); [newname]^[anchor] on last segment renames and positions"}

            {name: "md",   args: ["key"],   flags: [{name: key, short: k, value: "key", description: "Override branch key for the H1 heading; H1 body becomes branch description"}, {name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on imported branch (0 clears)"}], description: "Import stdin markdown as nested keys under key"}
            {name: "prop", args: ["token"], flags: [{name: "lock-level", short: l, value: "0|1|2", description: "Set or clear cat lock on set-form branch target (0 clears)"}], description: "Set (key=value, ^key=value for head-insert) or read (key) a property"}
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

def fold-to-spec [k: string, v: any, depth: int = 1, cat_path: any = null, store: any = null] {
    let is_branch = (($v | describe) =~ "^record")
    let body_raw = if $is_branch { $v | transpose ck cv | where ck == "" | if ($in | is-empty) { "" } else { first | get cv } } else { $v | into string }
    let body = if ($body_raw | describe) =~ "^record" { "" } else { $body_raw | into string }
    let kids = if $is_branch {
        $v | transpose ck cv | where ck != "" | each {|r|
            let child_path = if $cat_path == null {
                null
            } else if ($cat_path | is-empty) {
                $r.ck
            } else {
                $"($cat_path)/($r.ck)"
            }
            fold-to-spec $r.ck $r.cv ($depth + 1) $child_path $store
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
    $raw | str trim --right --char "/"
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

def cat-impl [dto: record, global: record, store: record] {
    let path = if $dto.args.path != null { norm-path $dto.args.path } else { null }
    let max_lock = (ot-cat-lock-max ($path | default "") $store).output
    let force = ($dto.flags | get --optional force | default 0)
    if $force < $max_lock {
        error make {msg: $"cat-locked: requested force ($force) is below cat lock level ($max_lock)"}
    }
    let node = (ot-cat $store $path)
    # Build logical-node tree from the store node, then render via rope md + render walk.
    let logical = if (($node | describe) =~ "^record") {
        if $path != null {
            # Scoped cat: fold the branch rooted at path as a single logical-node tree.
            let key = ($path | split row "/" | last)
            [(fold-to-spec $key $node 1 $path $store)]
        } else {
            # Full-store cat: each top-level key becomes its own logical-node tree.
            $node | transpose k v | where k != "" | each {|r| fold-to-spec $r.k $r.v 1 $r.k $store}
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

def mv-impl [dto: record, global: record, store: record] {
    let src = (norm-path $dto.args.src)
    let dst = $dto.args.dst
    let src_final = ($src | split row "/" | last)
    let src_parent_segs = ($src | split row "/" | drop)
    let src_parent = if ($src_parent_segs | is-empty) { "" } else { $src_parent_segs | str join "/" }
    let dst_clean = ($dst | str trim --right --char "/")
    let dst_segs = ($dst_clean | split row "/")
    let last_seg = if ($dst_segs | is-empty) { "" } else { $dst_segs | last }
    # Compute the final displayed path based on dst form:
    # - "container/newname^[anchor]": result key = container/newname
    # - "container/^[anchor]": result key = container/src_final
    # - "newname^[anchor]" (no slash in dst): container derived from src parent; result = src_parent/newname
    # - "^[anchor]" (no slash in dst): container derived from src parent; result = src_parent/src_final
    # - Normal "container/...": result key = container/src_final (basename preserved)
    let final_key = if ($last_seg | str contains "^") {
        let caret_left = ($last_seg | split row "^" | first)
        let result_key = if ($caret_left | is-empty) { $src_final } else { $caret_left }
        let container_segs = ($dst_segs | drop)
        let container = if ($container_segs | is-empty) {
            # No slash in dst — derive container from src's parent path
            $src_parent
        } else {
            $container_segs | str join "/"
        }
        if ($container | is-empty) {
            $result_key
        } else {
            $"($container)/($result_key)"
        }
    } else if ($dst_clean | is-empty) {
        $src_final
    } else if ($dst | str ends-with "/") {
        $"($dst_clean)/($src_final)"
    } else {
        $dst_clean
    }
    let result = (ot-mv $src $dst $store)
    let final_store = (apply-command-lock-level $dto $result.store $final_key)
    print $"---\n($final_key)"
    $final_store
}

def cp-impl [dto: record, global: record, store: record] {
    let src = (norm-path $dto.args.src)
    let dst = $dto.args.dst
    let src_final = ($src | split row "/" | last)
    let src_parent_segs = ($src | split row "/" | drop)
    let src_parent = if ($src_parent_segs | is-empty) { "" } else { $src_parent_segs | str join "/" }
    let dst_clean = ($dst | str trim --right --char "/")
    let dst_segs = ($dst_clean | split row "/")
    let last_seg = if ($dst_segs | is-empty) { "" } else { $dst_segs | last }
    let final_key = if ($last_seg | str contains "^") {
        let caret_left = ($last_seg | split row "^" | first)
        let result_key = if ($caret_left | is-empty) { $src_final } else { $caret_left }
        let container_segs = ($dst_segs | drop)
        let container = if ($container_segs | is-empty) { $src_parent } else { $container_segs | str join "/" }
        if ($container | is-empty) { $result_key } else { $"($container)/($result_key)" }
    } else if ($dst_clean | is-empty) {
        $src_final
    } else if ($dst | str ends-with "/") {
        $"($dst_clean)/($src_final)"
    } else {
        let dst_node = (ot-get-node $dst_clean $store)
        if (($dst_node | describe) =~ "^record") {
            $"($dst_clean)/($src_final)"
        } else {
            $dst_clean
        }
    }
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
    $chain | reduce --fold $store {|dto store|
        match $dto.command {
            "lf"       => { lf-impl       $dto $global $store; $store }
            "cat"      => { cat-impl      $dto $global $store; $store }
            "cat-lock" => { cat-lock-impl $dto $global $store }
            "rm"       => { rm-impl       $dto $global $store }
            "mv"       => { mv-impl       $dto $global $store }
            "cp"       => { cp-impl       $dto $global $store }
            "md"       => { md-impl       $dto $global $store $stdin }
            "prop"     => { prop-impl $dto $global $store $stdin }
        }
    }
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
