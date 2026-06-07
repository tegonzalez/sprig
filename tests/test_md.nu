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

def sprig-md [store: string, key: string, content: string] {
    $content | with-env {SPRIG_STORE: $store} { ^nu $sprig_nu md $key }
}

def sprig-md-k [store: string, key: string, override_key: string, content: string] {
    $content | with-env {SPRIG_STORE: $store} { ^nu $sprig_nu md $key -k $override_key }
}

def sprig-exit [store: string, ...args: string] {
    with-env {SPRIG_STORE: $store} { ^nu $sprig_nu ...$args | complete } | get exit_code
}

def sprig-md-exit [store: string, key: string, content: string] {
    $content | with-env {SPRIG_STORE: $store} { ^nu $sprig_nu md $key | complete } | get exit_code
}

def cases [] { [

    # ── flat doc (only h2s) ──────────────────────────────────────────────────

    {name: "md-01-flat-doc-h2s-are-siblings-at-depth-1"
     iut: {|_| with-store {|s|
         let doc = "## Alpha\nalpha content\n\n## Beta\nbeta content"
         sprig-md $s "root" $doc
         let alpha = (sprig $s "root/alpha" | str trim)
         let beta  = (sprig $s "root/beta"  | str trim)
         [$alpha $beta]
     }}
     input: null
     expected: ["alpha content" "beta content"]
     runner: "value"}

    # ── nested doc (h1 + h2 + h3) ───────────────────────────────────────────

    {name: "md-02-nested-doc-three-level-tree"
     iut: {|_| with-store {|s|
         let doc = "# Top\ntop content\n\n## Middle\nmiddle content\n\n### Bottom\nbottom content"
         sprig-md $s "root" $doc
         # bottom is a leaf — direct read works; top and middle are branches so use cat.
         let bottom = (sprig $s "root/top/middle/bottom" | str trim)
         let top_cat    = (sprig $s cat "root/top/"    | str trim)
         let middle_cat = (sprig $s cat "root/top/middle/" | str trim)
         [$top_cat $middle_cat $bottom]
     }}
     input: null
     expected: ["# top\ntop content\n\n## middle\nmiddle content\n\n### bottom\nbottom content" "# middle\nmiddle content\n\n## bottom\nbottom content" "bottom content"]
     runner: "value"}

    # ── h1 then h3 gap: h3 at depth 2, not depth 3 ──────────────────────────

    {name: "md-03-h1-then-h3-gap-becomes-depth-2"
     iut: {|_| with-store {|s|
         let doc = "# Section\nsec content\n\n### Deep\ndeep content"
         sprig-md $s "root" $doc
         # h3 after h1: stack has [h1], h3 pops nothing (h3 level 3 > h1 level 1),
         # pushes h3 → stack=[h1,h3] → depth 2, path=root/section/deep
         sprig $s "root/section/deep" | str trim
     }}
     input: null
     expected: "deep content"
     runner: "value"}

    # ── preamble before first heading ────────────────────────────────────────

    {name: "md-04-preamble-becomes-own-value"
     iut: {|_| with-store {|s|
         let doc = "This is preamble text.\n\n## Section\nsection content"
         sprig-md $s "root" $doc
         sprig $s cat "root/" | str trim
     }}
     input: null
     expected: "# root\nThis is preamble text.\n\n## section\nsection content"
     runner: "value"}


    # ── heading with content + child headings ─────────────────────────────────

    {name: "md-05-heading-with-content-and-children"
     iut: {|_| with-store {|s|
         let doc = "## Parent\nparent own value\n\n### Child\nchild value"
         sprig-md $s "root" $doc
         let parent_cat = (sprig $s cat "root/parent/" | str trim)
         let child  = (sprig $s "root/parent/child" | str trim)
         [$parent_cat $child]
     }}
     input: null
     expected: ["# parent\nparent own value\n\n## child\nchild value" "child value"]
     runner: "value"}

    # ── empty heading body ────────────────────────────────────────────────────

    {name: "md-06-empty-heading-body-is-empty-string"
     iut: {|_| with-store {|s|
         let doc = "## Empty\n\n## Next\nnext content"
         sprig-md $s "root" $doc
         # empty body is not written; key does not exist — try returns "" on not-found
         try { sprig $s "root/empty" | str trim } catch { "" }
     }}
     input: null
     expected: ""
     runner: "value"}

    {name: "md-14-root-dot-import-keeps-h1s-at-root-only"
     iut: {|_| with-store {|s|
         let doc = "# l1\ntest\n\n## l11\nok\n\n### l111\nhere\n\n# l2\n\n## l12---ok\n\n### l121---next\ntest hello world"
         sprig-md $s "." $doc
         let root = (sprig $s lf)
         let has_l1 = ($root | str contains "l1/")
         let has_l2 = ($root | str contains "l2/")
         let no_l11 = not ($root | str contains "l11")
         let no_l12 = not ($root | str contains "l12---ok")
         $has_l1 and $has_l2 and $no_l11 and $no_l12
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "md-15-empty-heading-without-children-materializes-branch"
     iut: {|_| with-store {|s|
         let doc = "# Empty"
         sprig-md $s "root" $doc
         let out = (sprig $s lf "root/")
         $out | str contains "empty/"
     }}
     input: null
     expected: true
     runner: "value"}

    # ── md with bare key succeeds ─────────────────────────────────────────────

    {name: "md-07-bare-key-succeeds"
     iut: {|_| with-store {|s|
         let doc = "## NewKey\nnew value"
         sprig-md-exit $s "root" $doc
     }}
     input: null
     expected: 0
     runner: "value"}

    # ── slug generation: spaces, punctuation, uppercase ───────────────────────

    {name: "md-09-slug-normalises-spaces-punctuation-uppercase"
     iut: {|_| with-store {|s|
         let doc = "## Hello, World! (Test)\nslug content"
         sprig-md $s "root" $doc
         sprig $s "root/hello-world-test" | str trim
     }}
     input: null
     expected: "slug content"
     runner: "value"}

    # ── same-level siblings: two h2s both at depth 1 ─────────────────────────

    {name: "md-10-same-level-siblings-both-at-depth-1"
     iut: {|_| with-store {|s|
         let doc = "## First\nfirst value\n\n## Second\nsecond value"
         sprig-md $s "root" $doc
         let first  = (sprig $s "root/first"  | str trim)
         let second = (sprig $s "root/second" | str trim)
         [$first $second]
     }}
     input: null
     expected: ["first value" "second value"]
     runner: "value"}

    # ── -k flag absent: behaviour identical to today ──────────────────────────

    {name: "md-11-no-k-flag-current-behavior-unchanged"
     iut: {|_| with-store {|s|
         let doc = "# My Title\ntitle content\n\n## Child\nchild value"
         sprig-md $s "root" $doc
         let cat_out   = (sprig $s cat "root/my-title/" | str trim)
         let child_val = (sprig $s "root/my-title/child" | str trim)
         [$cat_out $child_val]
     }}
     input: null
     expected: ["# my-title\ntitle content\n\n## child\nchild value" "child value"]
     runner: "value"}

    # ── -k with H1 present: H1 slug overridden, body preserved ───────────────

    {name: "md-12-k-flag-with-h1-overrides-slug"
     iut: {|_| with-store {|s|
         let doc = "# One-line principle run summary\nbranch description\n\n## Child\nchild value"
         sprig-md-k $s "root" "principle-run" $doc
         let cat_out    = (sprig $s cat "root/principle-run/" | str trim)
         let child_val  = (sprig $s "root/principle-run/child" | str trim)
         [$cat_out $child_val]
     }}
     input: null
     expected: ["# principle-run\nbranch description\n\n## child\nchild value" "child value"]
     runner: "value"}

    # ── -k with no H1: H2 becomes top-level under import path with -k key ────

    {name: "md-13-k-flag-with-no-h1-h2-under-import-path"
     iut: {|_| with-store {|s|
         let doc = "## Alpha\nalpha content\n\n## Beta\nbeta content"
         sprig-md-k $s "root" "my-key" $doc
         let alpha = (sprig $s "root/alpha" | str trim)
         let beta  = (sprig $s "root/beta"  | str trim)
         [$alpha $beta]
     }}
     input: null
     expected: ["alpha content" "beta content"]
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
