# Pure object-tree operations. No file I/O, no print, no exit.
# All exported functions accept store as a record value and return {store: record, output: any}.

use ./nu-lib/lib/log.nu *

# --- Internal helpers ---

# Normalize '.' and '..' segments in a split path.
# '.' => skip; '..' => pop last segment (error if stack empty = above root).
def normalize-path [segs: list<string>] {
    $segs | reduce --fold [] {|seg stack|
        if $seg == "." {
            $stack
        } else if $seg == ".." {
            if ($stack | is-empty) {
                error make {msg: "illegal-path: '..' above root"}
            }
            $stack | first (($stack | length) - 1)
        } else {
            $stack | append $seg
        }
    }
}

# Validate resolved storage segments. Command-layer placeholders must already be
# expanded before object-tree mutation reaches these paths.
def ensure-storage-key-segs [segs: list<string>] {
    if ($segs | any {|s| $s | str contains "@"}) {
        error make {msg: "illegal-key: '@' not allowed in stored keys"}
    }
    if ($segs | any {|s| $s | str contains "/"}) {
        error make {msg: "illegal-key: '/' not allowed inside a moniker segment"}
    }
    $segs
}


def is-branch [] {
    ($in | describe) =~ "^record"
}

def has-lit [key: string] {
    $in | transpose k v | any {|r| $r.k == $key}
}

def get-lit [key: string] {
    $in | transpose k v | where k == $key | if ($in | is-empty) { null } else { first | get v }
}

# Write a literal key (key may contain dots — not treated as path)
def set-lit [key: string, value: any] {
    let jk = ($key | to json)
    let jv = ($value | to json)
    $in | merge ($"{ ($jk): ($jv) }" | from json)
}

def del-lit [key: string] {
    $in | transpose k v | where k != $key | reduce -f {} {|row, acc|
        $acc | set-lit $row.k $row.v
    }
}

# Rebuild parent inserting key=val before anchor; anchor="" places at head.
def reorder-in [key: string, val: any, anchor: string] {
    let parent = $in
    if ($anchor | is-empty) {
        let without = (try { $parent | reject $key } catch {|e| log debug $"ot: reject failed for ($key), using parent as-is: ($e.msg)"; $parent })
        {} | insert $key $val | merge $without
    } else {
        if not ($anchor in ($parent | columns)) {
            error make {msg: $"not-found: anchor key '($anchor)'"}
        }
        $parent | transpose k v | reduce --fold {} {|row acc|
            if $row.k == $anchor {
                $acc | insert $key $val | insert $row.k $row.v
            } else {
                $acc | insert $row.k $row.v
            }
        }
    }
}

# Navigate to a sub-record by following plain-moniker segments through active branches.
def nav-to [segs: list<string>] {
    let store = $in
    mut cur = $store
    for seg in $segs {
        let next = ($cur | get -o $seg)
        if $next == null { return null }
        if not ($next | is-branch) { return null }
        $cur = $next
    }
    $cur
}

def normalize-branch-path [path: string] {
    let is_absolute = ($path | str starts-with "/")
    let path = if $is_absolute { $path | str replace --regex '^/+' '' } else { $path }
    let clean = ($path | str trim --right --char "/")
    if ($clean | is-empty) {
        return []
    }
    let segs = (normalize-path ($clean | split row "/"))
    ensure-storage-key-segs $segs
}

export def ot-normalize-path [path: string] {
    let segs = (normalize-branch-path $path)
    if ($segs | is-empty) {
        ""
    } else {
        $segs | str join "/"
    }
}

def cat-lock-level [node: any] {
    if not (($node | describe) =~ "^int") {
        return 0
    }
    if ($node in [1 2]) {
        $node
    } else {
        0
    }
}

def branch-cat-lock-level [branch: record] {
    let meta = ($branch | get -o "_sprig")
    if $meta == null or not ($meta | is-branch) {
        return 0
    }
    cat-lock-level ($meta | get -o "cat_lock")
}

def max-cat-lock-in [node: any] {
    if not ($node | is-branch) {
        return 0
    }
    mut max_level = (branch-cat-lock-level $node)
    for row in ($node | transpose k v | where {|r| $r.k != "" and $r.k != "_sprig"}) {
        let child_level = (max-cat-lock-in $row.v)
        if $child_level > $max_level {
            $max_level = $child_level
        }
    }
    $max_level
}

def hide-sprig-metadata [node: any, root: bool] {
    if not ($node | is-branch) {
        return $node
    }
    $node | transpose k v | where {|r|
        if $root {
            not ($r.k | str starts-with "_")
        } else {
            $r.k != "_sprig"
        }
    } | reduce --fold {} {|r acc|
        $acc | set-lit $r.k (hide-sprig-metadata $r.v false)
    }
}

def summary-line [value: any] {
    if $value == null {
        return ""
    }
    if ($value | describe) =~ "^record" {
        return ""
    }
    $value | into string | lines | if ($in | is-empty) { "" } else { first }
}

# Set a value at a nested path (all segments are plain monikers).
def set-at [segs: list<string>, value: any] {
    let store = $in
    if ($segs | length) == 1 {
        $store | upsert ($segs | first) $value
    } else {
        let head = ($segs | first)
        let tail = ($segs | skip 1)
        let branch = ($store | get $head)
        $store | upsert $head ($branch | set-at $tail $value)
    }
}

# Remove a key at a nested path (all segments are plain monikers).
def del-at [segs: list<string>] {
    let store = $in
    if ($segs | length) == 1 {
        $store | reject ($segs | first)
    } else {
        let head = ($segs | first)
        let tail = ($segs | skip 1)
        let branch = ($store | get $head)
        $store | upsert $head ($branch | del-at $tail)
    }
}

# Walk parent_segs left-to-right, creating missing branches and promoting leaves to branches.
def vivify-path [segs: list, store: record] {
    $segs | enumerate | reduce --fold $store {|item acc|
        let seg = $item.item
        let prefix = ($segs | first $item.index)
        let parent = if ($prefix | is-empty) { $acc } else { $acc | nav-to $prefix }
        let node = ($parent | get -o $seg)
        let new_parent = if $node == null {
            $parent | upsert $seg {}
        } else if not ($node | is-branch) {
            $parent | upsert $seg ({} | upsert "" $node)
        } else {
            $parent
        }
        if ($prefix | is-empty) {
            $new_parent
        } else {
            $acc | set-at $prefix $new_parent
        }
    }
}

# --- Exports ---

export def ot-set [path: string, value: string, store: record] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let is_absolute = ($path | str starts-with "/")
    let path = if $is_absolute { $path | str replace --regex '^/+' '' } else { $path }
    let segs_raw = ($path | split row "/")
    let final_raw = ($segs_raw | last)
    let lifo = ($final_raw | str starts-with "^")
    let final = if $lifo { $final_raw | str replace --regex '^\^' '' } else { $final_raw }
    let parent_segs_raw = ($segs_raw | drop)

    if ($parent_segs_raw | any {|s| $s | str starts-with "^"}) {
        error make {msg: "illegal-key: '^' prefix only valid on final path segment"}
    }

    # Normalize '.' and '..' in the full segment list (parent + final)
    let segs = (normalize-path ($parent_segs_raw | append $final))
    ensure-storage-key-segs $segs | ignore
    let parent_segs = ($segs | drop)

    let vivified = if ($parent_segs | is-empty) {
        $store
    } else {
        vivify-path $parent_segs $store
    }

    let parent = if ($parent_segs | is-empty) {
        $vivified
    } else {
        $vivified | nav-to $parent_segs
    }

    let existing = ($parent | get -o $final)
    let updated_parent = if $lifo {
        let new_val = if $existing != null and ($existing | is-branch) {
            $existing | upsert "" $value
        } else { $value }
        let base = if $existing != null { try { $parent | reject $final } catch {|e| log debug $"ot: reject failed for ($final), using parent as-is: ($e.msg)"; $parent } } else { $parent }
        {} | insert $final $new_val | merge $base
    } else if $existing != null and ($existing | is-branch) {
        $parent | upsert $final ($existing | upsert "" $value)
    } else {
        $parent | set-lit $final $value
    }

    let new_store = if ($parent_segs | is-empty) {
        $updated_parent
    } else {
        $vivified | set-at $parent_segs $updated_parent
    }
    {store: $new_store, output: null}
}

export def ot-ensure-branch [path: string, store: record] {
    let is_absolute = ($path | str starts-with "/")
    let path = if $is_absolute { $path | str replace --regex '^/+' '' } else { $path }
    let clean = ($path | str trim --right --char "/")
    let segs = (normalize-path ($clean | split row "/"))

    if ($segs | is-empty) {
        return {store: $store, output: null}
    }
    ensure-storage-key-segs $segs | ignore

    {store: (vivify-path $segs $store), output: null}
}

export def ot-get [path: string, store: record] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let is_absolute = ($path | str starts-with "/")
    let path = if $is_absolute { $path | str replace --regex '^/+' '' } else { $path }
    let segs = (normalize-path ($path | split row "/"))
    let parent_segs = ($segs | drop)
    let final = ($segs | last)

    let parent = if ($parent_segs | is-empty) {
        $store
    } else {
        $store | nav-to $parent_segs
    }

    if $parent == null {
        error make {msg: $"not-found: '($path)'"}
    }

    # Try active branch lookup first
    let node = ($parent | get -o $final)
    if $node != null {
        if ($node | is-branch) {
            let rows = ($node | transpose k v | where k != "" | each {|r|
                {key: $r.k, value: ($r.v | if ($in | is-branch) { $r.v | get-lit "" | default "" } else { $in })}
            })
            return {store: $store, output: $rows}
        } else {
            return {store: $store, output: $node}
        }
    }

    error make {msg: $"not-found: '($path)'"}
}


export def ot-cat-lock-set [path: string, level: int, store: record] {
    if $level < 0 or $level > 2 {
        error make {msg: $"invalid-cat-lock-level: ($level)"}
    }
    if $level == 0 {
        return (ot-cat-lock-clear $path $store)
    }

    let branch_segs = (normalize-branch-path $path)
    let meta_parent_segs = ($branch_segs | append "_sprig")
    let vivified = if ($meta_parent_segs | is-empty) {
        $store
    } else {
        vivify-path $meta_parent_segs $store
    }
    let new_store = ($vivified | set-at ($meta_parent_segs | append "cat_lock") $level)
    {store: $new_store, output: null}
}

export def ot-cat-lock-clear [path: string, store: record] {
    let branch_segs = (normalize-branch-path $path)
    let vivified = if ($branch_segs | is-empty) {
        $store
    } else {
        vivify-path $branch_segs $store
    }
    let branch = if ($branch_segs | is-empty) {
        $vivified
    } else {
        $vivified | nav-to $branch_segs
    }
    let meta = ($branch | get -o "_sprig")
    if $meta == null or not ($meta | is-branch) {
        return {store: $vivified, output: null}
    }
    let updated_meta = if ($meta | has-lit "cat_lock") {
        $meta | del-lit "cat_lock"
    } else {
        $meta
    }
    let updated_branch = ($branch | upsert "_sprig" $updated_meta)
    let new_store = if ($branch_segs | is-empty) {
        $updated_branch
    } else {
        $vivified | set-at $branch_segs $updated_branch
    }
    {store: $new_store, output: null}
}

export def ot-cat-lock-get [path: string, store: record] {
    let branch_segs = (normalize-branch-path $path)
    let branch = if ($branch_segs | is-empty) {
        $store
    } else {
        $store | nav-to $branch_segs
    }
    let level = if $branch == null or not ($branch | is-branch) {
        0
    } else {
        branch-cat-lock-level $branch
    }
    {store: $store, output: $level}
}

export def ot-cat-lock-max [path: string, store: record] {
    let branch_segs = (normalize-branch-path $path)
    let node = if ($branch_segs | is-empty) {
        $store
    } else {
        $store | nav-to $branch_segs
    }
    let level = if $node == null {
        0
    } else {
        max-cat-lock-in $node
    }
    {store: $store, output: $level}
}

export def ot-rm [path: string, store: record] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let is_absolute = ($path | str starts-with "/")
    let path = if $is_absolute { $path | str replace --regex '^/+' '' } else { $path }
    let trailing_slash = ($path | str ends-with "/")
    let clean_path = if $trailing_slash { $path | str trim --right --char "/" } else { $path }
    let segs = (normalize-path ($clean_path | split row "/"))
    let parent_segs = ($segs | drop)
    let final = ($segs | last)

    let parent = if ($parent_segs | is-empty) {
        $store
    } else {
        let p = ($store | nav-to $parent_segs)
        if $p == null {
            # No active branch — fall back to literal key removal at root
            if not $trailing_slash and ($store | has-lit $clean_path) {
                let new_store = ($store | del-lit $clean_path)
                return {store: $new_store, output: null}
            }
            error make {msg: $"not-found: cannot navigate to parent of '($clean_path)'"}
        }
        $p
    }

    let node = ($parent | get -o $final)

    if not $trailing_slash {
        if $node != null and ($node | is-branch) {
            error make {msg: $"type-mismatch: '($final)' is a branch; use trailing slash to remove branch"}
        }
        let updated_parent = if ($parent | has-lit $final) {
            $parent | del-lit $final
        } else if $node != null {
            $parent | reject $final
        } else {
            error make {msg: $"not-found: '($clean_path)'"}
        }
        let new_store = if ($parent_segs | is-empty) {
            $updated_parent
        } else {
            $store | set-at $parent_segs $updated_parent
        }
        return {store: $new_store, output: null}
    }

    if $node == null or not ($node | is-branch) {
        error make {msg: $"type-mismatch: '($final)' is not a branch"}
    }
    let updated_parent = ($parent | reject $final)
    let new_store = if ($parent_segs | is-empty) {
        $updated_parent
    } else {
        $store | set-at $parent_segs $updated_parent
    }
    {store: $new_store, output: null}
}

export def ot-mv [src: string, dst: string, store: record] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let is_absolute_src = ($src | str starts-with "/")
    let src = if $is_absolute_src { $src | str replace --regex '^/+' '' } else { $src }
    let is_absolute_dst = ($dst | str starts-with "/")
    let dst = if $is_absolute_dst { $dst | str replace --regex '^/+' '' } else { $dst }
    let dst_trailing_slash = ($dst | str ends-with "/")

    let src_segs = (normalize-path ($src | split row "/"))
    let src_parent_segs = ($src_segs | drop)
    let src_final = ($src_segs | last)

    # Resolve dst: strip trailing slash, handle '..' relative to src parent.
    # A '^' anywhere in the last segment signals reorder/rename-and-insert mode.
    # Binary split on the first '^' in the last segment:
    #   left  = result key (empty → use src_final)
    #   right = anchor    (empty → head-insert)
    # The left part is used for path resolution; the full "left^right" form is
    # re-applied to the last resolved segment so the reorder block can split it again.
    let dst_clean = ($dst | str trim --right --char "/")
    let dst_raw_segs = ($dst_clean | split row "/")
    # Detect '^' anywhere in the last segment (only meaningful on the last)
    let dst_last_has_caret = (not ($dst_raw_segs | is-empty)) and (($dst_raw_segs | last) | str contains "^")
    # Binary split on first '^' in last segment; left is used for path normalization
    let dst_caret_left = if $dst_last_has_caret {
        $dst_raw_segs | last | split row "^" | first
    } else { "" }
    let dst_caret_right = if $dst_last_has_caret {
        let parts = ($dst_raw_segs | last | split row "^")
        if ($parts | length) > 1 { $parts | skip 1 | str join "^" } else { "" }
    } else { "" }
    # Bare caret: single segment containing '^' with a non-dotdot left part →
    # src-relative routing (container = src's own parent).
    let dst_bare_caret = $dst_last_has_caret and ($dst_raw_segs | length) == 1 and ($dst_caret_left != "..")
    # Build normalization segments: if left is non-empty, use it as the last path segment;
    # if left is empty, just drop the caret segment entirely (no key to add to the path).
    let dst_norm_segs = if $dst_last_has_caret {
        if ($dst_caret_left | is-empty) {
            $dst_raw_segs | drop
        } else {
            ($dst_raw_segs | drop) | append $dst_caret_left
        }
    } else {
        $dst_raw_segs
    }
    let dst_has_dotdot = ($dst_norm_segs | any {|s| $s == ".."})
    let dst_resolved_plain = if $dst_has_dotdot {
        normalize-path ($src_parent_segs | append $dst_norm_segs)
    } else {
        normalize-path $dst_norm_segs
    }
    # Re-apply the caret marker to produce dst_resolved_segs.
    # Two cases:
    # - left is non-empty (e.g. "newname^anchor"): the key name was part of the path;
    #   apply "key^anchor" to the last resolved segment.
    # - left is empty (e.g. "^anchor" or "^"): no key in the path; append a synthetic
    #   "^anchor" segment so that drop() on dst_resolved_segs yields the container path.
    let dst_resolved_segs = if $dst_last_has_caret {
        if ($dst_caret_left | is-empty) {
            # Synthetic caret segment marks reorder mode; container = dst_resolved_plain
            $dst_resolved_plain | append $"^($dst_caret_right)"
        } else {
            # Key was in the path; apply "key^anchor" to last resolved segment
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

    # Validate src exists
    let src_parent = if ($src_parent_segs | is-empty) { $store } else {
        let p = ($store | nav-to $src_parent_segs)
        if $p == null { error make {msg: $"not-found: src parent '($src_parent_segs | str join '/')'"}  }
        $p
    }
    let src_val = ($src_parent | get -o $src_final)
    if $src_val == null { error make {msg: $"not-found: '($src)'"} }

    # Reorder mode: last resolved segment contains '^'
    # "container/newname^anchor" means: move src into container, inserting before anchor
    # (or at head if anchor is empty) under the key newname (or src_final if newname is empty).
    # Bare single-segment "newname^" or "^" is src-relative: resolves to src's own parent.
    let dst_last = if ($dst_resolved_segs | is-empty) { "" } else { $dst_resolved_segs | last }
    if ($dst_last | str contains "^") {
        let dst_container_segs = ($dst_resolved_segs | drop)
        # Binary split on first '^': left = result key, right = anchor
        let split_parts = ($dst_last | split row "^")
        let result_key_raw = ($split_parts | first)
        let anchor = if ($split_parts | length) > 1 { $split_parts | skip 1 | str join "^" } else { "" }
        let result_key = if ($result_key_raw | is-empty) { $src_final } else { $result_key_raw }
        ensure-storage-key-segs ($dst_container_segs | append $result_key) | ignore
        # Bare caret (no explicit container, no dotdot) is src-relative: resolve to src's own parent.
        # Explicitly resolved containers (e.g. ^.. → root) keep their resolved path.
        let resolved_container_segs = if $dst_bare_caret { $src_parent_segs } else { $dst_container_segs }
        ensure-storage-key-segs ($resolved_container_segs | append $result_key) | ignore
        let store_without = ($store | del-at $src_segs)
        let dst_container = if ($resolved_container_segs | is-empty) { $store_without } else {
            let p = ($store_without | nav-to $resolved_container_segs)
            if $p == null { error make {msg: $"not-found: dst container '($resolved_container_segs | str join '/')'"}  }
            $p
        }
        # When result_key differs from src_final (rename), guard against overwriting an existing key.
        if $result_key != $src_final and ($dst_container | get -o $result_key) != null {
            let loc = if ($resolved_container_segs | is-empty) { $result_key } else { ($resolved_container_segs | str join "/") + "/" + $result_key }
            error make {msg: $"already-exists: '($loc)'"}
        }
        let new_container = ($dst_container | reorder-in $result_key $src_val $anchor)
        let new_store = if ($resolved_container_segs | is-empty) {
            $new_container
        } else {
            $store_without | set-at $resolved_container_segs $new_container
        }
        return {store: $new_store, output: null}
    }

    # Normal move: split on trailing slash (or dotdot resolution, which always yields a container).
    # No trailing slash and no dotdot → exact-relocate: full target path; parent must exist; target must not exist; tail.
    # Trailing slash or dotdot → into-container: dst_resolved_segs is the container; must exist and be a branch; src basename at tail.
    if not $dst_trailing_slash and not $dst_has_dotdot {
        let target_segs = $dst_resolved_segs
        ensure-storage-key-segs $target_segs | ignore
        if ($target_segs | is-empty) { error make {msg: "illegal-mv: dst resolves to root; cannot exact-relocate to root"} }
        let target_key = ($target_segs | last)
        let target_parent_segs = ($target_segs | drop)
        if $target_segs == $src_segs { error make {msg: "illegal-mv: src and dst resolve to the same location"} }
        let src_len = ($src_segs | length)
        let tgt_len = ($target_segs | length)
        if $tgt_len > $src_len and ($target_segs | first $src_len) == $src_segs {
            error make {msg: "illegal-mv: dst is a descendant of src"}
        }
        let store_without = ($store | del-at $src_segs)
        let parent_after = if ($target_parent_segs | is-empty) { $store_without } else {
            let p = ($store_without | nav-to $target_parent_segs)
            if $p == null { error make {msg: $"not-found: dst parent '($target_parent_segs | str join '/')'"}  }
            $p
        }
        if ($parent_after | get -o $target_key) != null {
            error make {msg: $"already-exists: '($target_segs | str join '/')' — use dst/ to move into an existing branch"}
        }
        let new_store = ($store_without | set-at $target_segs $src_val)
        return {store: $new_store, output: null}
    }

    # Into-container: dst_resolved_segs is the parent container; must exist and be a branch.
    # Final key = dst_container/src_final (basename preserved).
    let dst_container_segs = $dst_resolved_segs

    # Guard: self-move and containment — src cannot be its own container or an ancestor of dst.
    let src_len = ($src_segs | length)
    let dst_len = ($dst_container_segs | length)
    if $dst_len >= $src_len and ($dst_container_segs | first $src_len) == $src_segs {
        let detail = if $dst_len == $src_len { "src and dst resolve to the same location" } else { "dst container is a descendant of src" }
        error make {msg: $"illegal-mv: ($detail)"}
    }

    let dst_container = if ($dst_container_segs | is-empty) {
        $store
    } else {
        let dst_parent_segs = ($dst_container_segs | drop)
        let dst_key = ($dst_container_segs | last)
        let dst_parent = if ($dst_parent_segs | is-empty) { $store } else { $store | nav-to $dst_parent_segs }
        if $dst_parent == null { error make {msg: $"not-found: dst '($dst_container_segs | str join '/')'"}  }
        let dst_node = ($dst_parent | get -o $dst_key)
        if $dst_node == null { error make {msg: $"not-found: dst '($dst_container_segs | str join '/')'"}  }
        if not ($dst_node | is-branch) { error make {msg: $"not-a-branch: dst '($dst)' is a leaf"} }
        $dst_node
    }
    let store_without = ($store | del-at $src_segs)
    let dst_container_after = if ($dst_container_segs | is-empty) { $store_without } else { $store_without | nav-to $dst_container_segs }
    let final_segs = ($dst_container_segs | append $src_final)
    ensure-storage-key-segs $final_segs | ignore
    let dst_existing = ($dst_container_after | get -o $src_final)
    if $dst_existing != null { error make {msg: $"already-exists: '($dst_container_segs | str join '/')/($src_final)'"} }
    let new_store = ($store_without | set-at $final_segs $src_val)
    {store: $new_store, output: null}
}

export def ot-rn [path: string, new_id: string, store: record] {
    # Validate new_id: must be a bare moniker — no '/' allowed
    if ($new_id | str contains "/") {
        error make {msg: $"illegal-key: new-id '($new_id)' must not contain '/'"}
    }
    if ($new_id | str contains "@") {
        error make {msg: "illegal-key: '@' not allowed in stored keys"}
    }

    # Resolve src path
    let is_absolute = ($path | str starts-with "/")
    let path = if $is_absolute { $path | str replace --regex '^/+' '' } else { $path }
    let src_segs = (normalize-path ($path | split row "/"))
    let src_parent_segs = ($src_segs | drop)
    let src_final = ($src_segs | last)

    # Validate src exists
    let src_parent = if ($src_parent_segs | is-empty) { $store } else {
        let p = ($store | nav-to $src_parent_segs)
        if $p == null { error make {msg: $"not-found: '($path)'"} }
        $p
    }
    let src_val = ($src_parent | get -o $src_final)
    if $src_val == null { error make {msg: $"not-found: '($path)'"} }

    # Non-destructive: error if new_id already exists in same parent
    # Vacate src first so renaming to same name doesn't false-positive
    let store_without = ($store | del-at $src_segs)
    let parent_after = if ($src_parent_segs | is-empty) { $store_without } else {
        $store_without | nav-to $src_parent_segs
    }
    let existing = ($parent_after | get -o $new_id)
    if $existing != null {
        let parent_path = if ($src_parent_segs | is-empty) { "" } else { $src_parent_segs | str join "/" }
        let full_dst = if ($parent_path | is-empty) { $new_id } else { $"($parent_path)/($new_id)" }
        error make {msg: $"already-exists: '($full_dst)'"}
    }

    # Construct dst as parent_segs / new_id
    let dst_segs = ($src_parent_segs | append $new_id)
    let new_store = ($store_without | set-at $dst_segs $src_val)
    {store: $new_store, output: null}
}

export def ot-cp [src: string, dst: string, store: record] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let is_absolute_src = ($src | str starts-with "/")
    let src = if $is_absolute_src { $src | str replace --regex '^/+' '' } else { $src }
    let is_absolute_dst = ($dst | str starts-with "/")
    let dst = if $is_absolute_dst { $dst | str replace --regex '^/+' '' } else { $dst }
    let dst_trailing_slash = ($dst | str ends-with "/")
    let src_segs = (normalize-path ($src | split row "/"))
    let src_parent_segs = ($src_segs | drop)
    let src_final = ($src_segs | last)

    # Validate src exists
    let src_val = (ot-get-node $src $store)
    if $src_val == null { error make {msg: $"not-found: '($src)'"} }

    # Resolve dst: strip trailing slash
    # A '^' anywhere in the last segment signals reorder/rename-and-insert mode.
    # Binary split on the first '^' in the last segment:
    #   left  = result key (empty → use src_final)
    #   right = anchor    (empty → head-insert)
    let dst_clean = ($dst | str trim --right --char "/")
    let dst_raw_segs = ($dst_clean | split row "/")
    let dst_last_has_caret = (not ($dst_raw_segs | is-empty)) and (($dst_raw_segs | last) | str contains "^")
    let dst_caret_left = if $dst_last_has_caret {
        $dst_raw_segs | last | split row "^" | first
    } else { "" }
    let dst_caret_right = if $dst_last_has_caret {
        let parts = ($dst_raw_segs | last | split row "^")
        if ($parts | length) > 1 { $parts | skip 1 | str join "^" } else { "" }
    } else { "" }
    let dst_norm_segs = if $dst_last_has_caret {
        if ($dst_caret_left | is-empty) {
            $dst_raw_segs | drop
        } else {
            ($dst_raw_segs | drop) | append $dst_caret_left
        }
    } else {
        $dst_raw_segs
    }
    let dst_has_dotdot = ($dst_norm_segs | any {|s| $s == ".."})
    let dst_resolved_plain = if $dst_has_dotdot {
        normalize-path ($src_parent_segs | append $dst_norm_segs)
    } else {
        normalize-path $dst_norm_segs
    }
    let dst_resolved_segs = if $dst_last_has_caret {
        if ($dst_caret_left | is-empty) {
            # Synthetic caret segment marks reorder mode; container = dst_resolved_plain
            $dst_resolved_plain | append $"^($dst_caret_right)"
        } else {
            # Key was in the path; apply "key^anchor" to last resolved segment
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

    # Reorder mode: last resolved segment contains '^'
    # "container/newname^anchor" means: copy src into container, inserting before anchor
    # (or at head if anchor is empty) under the key newname (or src_final if newname is empty).
    # Bare single-segment "newname^" or "^" is src-relative: resolves to src's own parent.
    let dst_last = if ($dst_resolved_segs | is-empty) { "" } else { $dst_resolved_segs | last }
    if ($dst_last | str contains "^") {
        let dst_container_segs = ($dst_resolved_segs | drop)
        # Binary split on first '^': left = result key, right = anchor
        let split_parts = ($dst_last | split row "^")
        let result_key_raw = ($split_parts | first)
        let anchor = if ($split_parts | length) > 1 { $split_parts | skip 1 | str join "^" } else { "" }
        let result_key = if ($result_key_raw | is-empty) { $src_final } else { $result_key_raw }
        # Bare caret (no explicit container) is src-relative: use src's parent container
        let resolved_container_segs = if ($dst_container_segs | is-empty) { $src_parent_segs } else { $dst_container_segs }
        ensure-storage-key-segs ($resolved_container_segs | append $result_key) | ignore
        let dst_container = if ($resolved_container_segs | is-empty) { $store } else {
            let p = ($store | nav-to $resolved_container_segs)
            if $p == null { error make {msg: $"not-found: dst container '($resolved_container_segs | str join '/')'"}  }
            $p
        }
        if ($dst_container | get -o $result_key) != null { error make {msg: $"already-exists: '($resolved_container_segs | str join '/')/($result_key)'"} }
        let new_container = ($dst_container | reorder-in $result_key $src_val $anchor)
        let new_store = if ($resolved_container_segs | is-empty) {
            $new_container
        } else {
            $store | set-at $resolved_container_segs $new_container
        }
        return {store: $new_store, output: null}
    }

    # Normal copy: split on trailing slash (or dotdot resolution, which always yields a container).
    # No trailing slash and no dotdot → exact-copy: full target path; parent must exist; target must not exist.
    # Trailing slash or dotdot → into-container: must exist and be a branch; src basename at tail.
    if not $dst_trailing_slash and not $dst_has_dotdot {
        let target_segs = $dst_resolved_segs
        ensure-storage-key-segs $target_segs | ignore
        if ($target_segs | is-empty) { error make {msg: "illegal-cp: dst resolves to root; cannot exact-copy to root"} }
        let target_key = ($target_segs | last)
        let target_parent_segs = ($target_segs | drop)
        let parent = if ($target_parent_segs | is-empty) { $store } else {
            let p = ($store | nav-to $target_parent_segs)
            if $p == null { error make {msg: $"not-found: dst parent '($target_parent_segs | str join '/')'"}  }
            $p
        }
        let dst_node = ($parent | get -o $target_key)
        if $dst_node == null {
            error make {msg: $"not-found: '($target_segs | str join '/')' — use dst/ to copy into an existing branch"}
        }
        if not ($dst_node | is-branch) {
            error make {msg: $"already-exists: '($target_segs | str join '/')' — use dst/ to copy into an existing branch"}
        }
        # dst exists and is a branch — copy src into it using src basename
        let final_segs = ($target_segs | append $src_final)
        if ($dst_node | get -o $src_final) != null { error make {msg: $"already-exists: '($target_segs | str join '/')/($src_final)'"} }
        let new_store = ($store | set-at $final_segs $src_val)
        return {store: $new_store, output: null}
    }

    let dst_container_segs = $dst_resolved_segs
    let dst_container = if ($dst_container_segs | is-empty) {
        $store
    } else {
        let dst_parent_segs = ($dst_container_segs | drop)
        let dst_key = ($dst_container_segs | last)
        let dst_parent = if ($dst_parent_segs | is-empty) { $store } else { $store | nav-to $dst_parent_segs }
        if $dst_parent == null { error make {msg: $"not-found: dst '($dst_container_segs | str join '/')'"}  }
        let dst_node = ($dst_parent | get -o $dst_key)
        if $dst_node == null { error make {msg: $"not-found: dst '($dst_container_segs | str join '/')'"}  }
        if not ($dst_node | is-branch) { error make {msg: $"not-a-branch: dst '($dst)' is a leaf"} }
        $dst_node
    }
    let final_segs = ($dst_container_segs | append $src_final)
    ensure-storage-key-segs $final_segs | ignore
    if ($dst_container | get -o $src_final) != null { error make {msg: $"already-exists: '($dst_container_segs | str join '/')/($src_final)'"} }
    let new_store = ($store | set-at $final_segs $src_val)
    {store: $new_store, output: null}
}

export def ot-get-node [path: string, store: record] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let is_absolute = ($path | str starts-with "/")
    let path = if $is_absolute { $path | str replace --regex '^/+' '' } else { $path }
    let clean = ($path | str trim --right --char "/")
    let segs = (normalize-path ($clean | split row "/"))
    let parent_segs = ($segs | drop)
    let final = ($segs | last)

    let parent = if ($parent_segs | is-empty) {
        $store
    } else {
        $store | nav-to $parent_segs
    }

    if $parent == null { return ($store | get-lit $clean) }

    let node = ($parent | get -o $final)
    if $node != null { return $node }
    $parent | get-lit $final
}

export def ot-ls [store: record, path?: string] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let path = if ($path != null and ($path | str starts-with "/")) {
        $path | str replace --regex '^/+' ''
    } else { $path }
    let root = if ($path == null or $path == "") {
        $store
    } else {
        let clean = ($path | str trim --right --char "/")
        let segs  = (normalize-path ($clean | split row "/"))
        let node  = ($store | nav-to $segs)
        if $node != null {
            $node
        } else {
            # Path may point to a leaf — show it as a single row
            let leaf = (ot-get-node $clean $store)
            if $leaf == null { error make {msg: $"not-found: '($path)'"} }
            let display_val = if ($leaf | is-branch) {
                summary-line ($leaf | get-lit "" | default "")
            } else {
                summary-line $leaf
            }
            return [{key: ($segs | last), value: $display_val, kind: "leaf"}]
        }
    }

    let visible = if ($path == null or $path == "") {
        $root | transpose k v | where {|r| ($r.k != "") and not ($r.k | str starts-with "_")}
    } else {
        $root | transpose k v | where {|r| $r.k != "" and $r.k != "_sprig"}
    }
    $visible | each {|row|
        let key = $row.k
        let val = $row.v
        let kind = if ($val | is-branch) {
            "branch"
        } else {
            "leaf"
        }
        let display_key = if $kind == "branch" { $"($key)/" } else { $key }
        let display_val = if $kind == "branch" {
            summary-line ($val | get-lit "" | default "")
        } else {
            summary-line $val
        }
        {key: $display_key, value: $display_val, kind: $kind}
    }
}

export def ot-cat [store: record, path?: string] {
    # absolute when leading slash; bare paths are root-relative until CWD is introduced
    let path = if ($path != null and ($path | str starts-with "/")) {
        $path | str replace --regex '^/+' ''
    } else { $path }
    let root_node = ($path == null or $path == "")
    let node = if $root_node {
        $store
    } else {
        let segs = (normalize-path ($path | split row "/"))
        let found = ($store | nav-to $segs)
        if $found != null {
            $found
        } else {
            # nav-to returns null when the final segment is a leaf; navigate to parent instead
            let parent_segs = ($segs | drop)
            let final = ($segs | last)
            let parent = if ($parent_segs | is-empty) {
                $store
            } else {
                $store | nav-to $parent_segs
            }
            let leaf = if $parent != null { $parent | get -o $final } else { null }
            let result = if $leaf != null { $leaf } else { $store | get-lit $path }
            if $result == null {
                error make {msg: $"not-found: '($path)'"}
            }
            $result
        }
    }
    hide-sprig-metadata $node $root_node
}
