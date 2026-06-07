#!/usr/bin/env nu

use ../nu-lib/lib/test.nu *
use ../ot.nu *

def flat [json: string] { $json | from json }

# Error-capture helper: iut returns true if error message contains fragment
def err-iut [fn: closure, fragment: string] {
    try { do $fn; false } catch {|e| $e.msg | str contains $fragment}
}

def cases [] { [
    # === Set ===
    {name: "ot-s-01-set-leaf-at-root"
     iut: {|i| (ot-set $i.path $i.val $i.store).store.key}
     input: {path: "key", val: "val", store: {}}
     expected: "val"}

    {name: "ot-s-02-overwrite-existing-leaf"
     iut: {|i| (ot-set $i.path $i.val $i.store).store.key}
     input: {path: "key", val: "new", store: {key: "old"}}
     expected: "new"}

    {name: "ot-s-03-set-leaf-inside-active-branch"
     iut: {|i| (ot-set $i.path $i.val $i.store).store.auth.goal}
     input: {path: "auth/goal", val: "JWT", store: {auth: {goal: ""}}}
     expected: "JWT"}

    {name: "ot-s-04-set-on-branch-stores-own-value"
     iut: {|i|
         let s = (ot-set $i.path $i.val $i.store).store
         ot-ls $s | where key == "auth/" | first | get value
     }
     input: {path: "auth", val: "val", store: {auth: {goal: ""}}}
     expected: "val"}

    {name: "ot-s-06-set-with-missing-intermediate-auto-vivifies"
     iut: {|i| (ot-set $i.path $i.val $i.store).store.auth.goal}
     input: {path: "auth/goal", val: "JWT", store: {}}
     expected: "JWT"}

    {name: "ot-s-07-set-child-auto-promotes-leaf-to-branch"
     iut: {|i|
         let s = (ot-set $i.path $i.val $i.store).store
         [($s.auth | describe | str starts-with "record") ($s.auth | get "") $s.auth.constraints]
     }
     input: {path: "auth/constraints", val: "no migrations", store: {auth: "task"}}
     expected: [true "task" "no migrations"]}

    # === Get ===
    {name: "ot-g-01-get-leaf-at-root"
     iut: {|i| (ot-get $i.path $i.store).output}
     input: {path: "key", store: {key: "val"}}
     expected: "val"}

    {name: "ot-g-02-get-inside-active-branch"
     iut: {|i| (ot-get $i.path $i.store).output}
     input: {path: "auth/goal", store: {auth: {goal: "JWT"}}}
     expected: "JWT"}

    {name: "ot-g-03-get-branch-node-lists-children"
     iut: {|i| (ot-get $i.path $i.store).output | length}
     input: {path: "auth", store: {auth: {goal: "JWT", state: "ok"}}}
     expected: 2}

    {name: "ot-g-05-get-missing-key"
     iut: {|i| err-iut { ot-get $i.path $i.store } $i.frag}
     input: {path: "missing", store: {}, frag: "not-found"}
     expected: true}

    # === Key validation ===
    {name: "ot-v-01-mv-rejects-unexpanded-at-dst"
     iut: {|i| err-iut { ot-mv $i.src $i.dst $i.store } $i.frag}
     input: {src: "auth", dst: "_trash/auth-@", store: {auth: "JWT", _trash: {}}, frag: "illegal-key"}
     expected: true}

    {name: "ot-v-02-cp-rejects-unexpanded-at-dst"
     iut: {|i| err-iut { ot-cp $i.src $i.dst $i.store } $i.frag}
     input: {src: "auth", dst: "snapshots/auth-@^", store: {auth: "JWT", snapshots: {}}, frag: "illegal-key"}
     expected: true}

    {name: "ot-s-08-lifo-set-new-key-inserts-at-head"
     iut: {|i|
         let s = (ot-set $i.path $i.val $i.store).store
         $s | columns | first
     }
     input: {path: "^c", val: "3", store: {a: "1", b: "2"}}
     expected: "c"}

    {name: "ot-s-09-lifo-set-existing-key-moves-to-head"
     iut: {|i|
         let s = (ot-set $i.path $i.val $i.store).store
         [$s.c ($s | columns | first)]
     }
     input: {path: "^c", val: "new", store: {a: "1", b: "2", c: "old"}}
     expected: ["new" "c"]}

    {name: "ot-s-10-lifo-set-on-branch-moves-to-head-and-updates-own-value"
     iut: {|i|
         let s = (ot-set $i.path $i.val $i.store).store
         let own = (ot-ls $s | where key == "c/" | first | get value)
         [$own ($s | columns | first)]
     }
     input: {path: "^c", val: "updated", store: {a: "1", b: "2", c: {goal: "JWT"}}}
     expected: ["updated" "c"]}

    {name: "ot-s-11-lifo-set-nested-inserts-at-head-of-parent"
     iut: {|i|
         let s = (ot-set $i.path $i.val $i.store).store
         $s.root | columns | first
     }
     input: {path: "root/^z", val: "3", store: {root: {x: "1", y: "2"}}}
     expected: "z"}

    # === Copy ===
    {name: "ot-c-01-cp-into-existing-branch"
     iut: {|i|
         let s = (ot-cp $i.src $i.dst $i.store).store
         [$s.dest.item ($s | get -o item)]
     }
     input: {src: "item", dst: "dest/", store: {item: "val", dest: {}}}
     expected: ["val" "val"]}

    {name: "ot-c-02-cp-lifo-inserts-at-head-of-container"
     iut: {|i|
         let s = (ot-cp $i.src $i.dst $i.store).store
         [$s.dest.src ($s.dest | columns | first)]
     }
     input: {src: "src", dst: "dest/^a", store: {src: "val", dest: {a: "1", b: "2"}}}
     expected: ["val" "src"]}

    {name: "ot-c-03-bare-cp-routes-to-src-parent-not-root"
     iut: {|i|
         # bare ^ routes to src's parent container; already-exists error names src's container
         # (not root), confirming the routing is src-relative and not to root
         let msg = try { ot-cp $i.src "^" $i.store; "" } catch {|e| $e.msg}
         let names_src_parent = ($msg | str contains "sub/")
         let does_not_name_root_only = not ($msg == "already-exists: 'item'")
         [$names_src_parent $does_not_name_root_only]
     }
     input: {src: "sub/item", store: {a: "1", b: "2", sub: {x: "1", item: "val"}}}
     expected: [true true]}

    {name: "ot-c-03b-bare-cp-nested-into-sibling-of-parent"
     iut: {|i|
         # cp a node from one container into another with explicit container path; head-inserts
         let s = (ot-cp $i.src $i.dst $i.store).store
         let in_dst = ($s.dest | get -o item) != null
         let is_first = ($s.dest | columns | first) == "item"
         [$in_dst $is_first]
     }
     input: {src: "sub/item", dst: "dest/^", store: {sub: {item: "val"}, dest: {x: "1"}}}
     expected: [true true]}

    {name: "ot-c-04-reject-cp-when-dst-does-not-exist"
     iut: {|i| err-iut { ot-cp $i.src $i.dst $i.store } $i.frag}
     input: {src: "a", dst: "nonexistent", store: {a: "1"}, frag: "not-found"}
     expected: true}

    {name: "ot-cp-newname-head"
     iut: {|i|
         let s = (ot-cp $i.src $i.dst $i.store).store
         # a/x copied to b/newname, head-inserted
         let in_b = ($s.b | get -o newname) != null
         let src_still_exists = ($s.a | get -o x) != null
         let is_first = ($s.b | columns | first) == "newname"
         [$in_b $src_still_exists $is_first]
     }
     input: {src: "a/x", dst: "b/newname^", store: {a: {x: "val"}, b: {z: "other"}}}
     expected: [true true true]}

    {name: "ot-cp-implicit-parent"
     iut: {|i|
         let s = (ot-cp $i.src $i.dst $i.store).store
         # a/x copied to a/newname, head-inserted via bare single-seg "newname^"
         let in_a = ($s.a | get -o newname) != null
         let src_still_exists = ($s.a | get -o x) != null
         let is_first = ($s.a | columns | first) == "newname"
         [$in_a $src_still_exists $is_first]
     }
     input: {src: "a/x", dst: "newname^", store: {a: {y: "other", x: "val"}}}
     expected: [true true true]}

    # === Remove ===
    {name: "ot-r-01-remove-leaf"
     iut: {|i| (ot-rm $i.path $i.store).store | get -o key}
     input: {path: "key", store: {key: "val"}}
     expected: null}

    {name: "ot-r-02-reject-remove-branch-without-trailing-slash"
     iut: {|i| err-iut { ot-rm $i.path $i.store } $i.frag}
     input: {path: "auth", store: {auth: {}}, frag: "type-mismatch"}
     expected: true}

    {name: "ot-r-03-remove-branch-with-trailing-slash"
     iut: {|i| (ot-rm $i.path $i.store).store | get -o auth}
     input: {path: "auth/", store: {auth: {goal: "JWT"}}}
     expected: null}

    {name: "ot-r-03b-remove-branch-with-own-value-drops-value"
     iut: {|i|
         let s = (ot-rm $i.path $i.store).store
         $s | get -o auth
     }
     input: {path: "auth/", store: {auth: {"": "JWT", goal: "Bearer"}}}
     expected: null}

    {name: "ot-r-04-remove-flat-dotted-key-entry"
     iut: {|i|
         let s = (ot-rm $i.path (flat $i.store)).store
         $s | transpose k v | where k == "auth.goal" | is-empty
     }
     input: {path: "auth.goal", store: '{"auth.goal":"JWT"}'}
     expected: true}

    # === Move ===
    {name: "ot-m-01-move-leaf-into-existing-branch"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         [$s.dest.key ($s | get -o key)]
     }
     input: {src: "key", dst: "dest/", store: {key: "val", dest: {}}}
     expected: ["val" null]}

    {name: "ot-m-02-move-branch-into-existing-container"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         [$s.dest.auth.goal ($s | get -o auth)]
     }
     input: {src: "auth", dst: "dest/", store: {auth: {goal: "JWT"}, dest: {}}}
     expected: ["JWT" null]}

    {name: "ot-m-03-exact-relocate-to-new-path"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         [($s | get -o a) ($s | get -o b)]
     }
     input: {src: "a", dst: "b", store: {a: "1"}}
     expected: [null "1"]}

    {name: "ot-m-03b-exact-relocate-errors-when-dst-already-exists"
     iut: {|i| err-iut { ot-mv $i.src $i.dst $i.store } $i.frag}
     input: {src: "a", dst: "b", store: {a: "1", b: "2"}, frag: "already-exists"}
     expected: true}

    {name: "ot-m-03c-reject-move-when-dst-basename-already-exists"
     iut: {|i| err-iut { ot-mv $i.src $i.dst $i.store } $i.frag}
     input: {src: "a", dst: "dest", store: {a: "1", dest: {a: "existing"}}, frag: "already-exists"}
     expected: true}

    {name: "ot-m-04-reorder-before-anchor"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         $s | columns
     }
     input: {src: "c", dst: "^a", store: {a: "1", b: "2", c: "3"}}
     expected: ["c" "a" "b"]}

    {name: "ot-m-05-reorder-move-to-head"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         $s | columns
     }
     input: {src: "c", dst: "^", store: {a: "1", b: "2", c: "3"}}
     expected: ["c" "a" "b"]}

    {name: "ot-m-06-reorder-in-subtree"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         $s.root | columns
     }
     input: {src: "root/z", dst: "root/^x", store: {root: {x: "1", y: "2", z: "3"}}}
     expected: ["z" "x" "y"]}

    {name: "ot-m-07-dotdot-resolves-to-src-parent"
     iut: {|i|
         let s = (ot-mv $i.src ".." $i.store).store
         # loc moved from todos/a/ to todos/; todos/a/loc gone
         let in_parent = ($s.todos | get -o loc) != null
         let gone_from_child = ($s.todos.a | get -o loc) == null
         [$in_parent $gone_from_child]
     }
     input: {src: "todos/a/loc", store: {todos: {a: {loc: "path.nu"}}}}
     expected: [true true]}

    {name: "ot-m-08-dotdot-at-root-errors"
     iut: {|i| err-iut { ot-mv $i.src ".." $i.store } $i.frag}
     input: {src: "key", store: {key: "val"}, frag: "illegal-path"}
     expected: true}

    {name: "ot-m-09-dotdot-slash-caret-head-inserts-into-parent-container"
     iut: {|i|
         let s = (ot-mv $i.src "../^" $i.store).store
         # a moved from todos/ to root, head-inserted via ../^
         let at_root = ($s | get -o a) != null
         let gone_from_todos = ($s.todos | get -o a) == null
         let is_first = ($s | columns | first) == "a"
         [$at_root $gone_from_todos $is_first]
     }
     input: {src: "todos/a", store: {todos: {a: {loc: "path.nu"}, loc: "path.nu"}}}
     expected: [true true true]}

    {name: "ot-mv-newname-head"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x moved to a/newname, head-inserted
         let in_a = ($s.a | get -o newname) != null
         let old_gone = ($s.a | get -o x) == null
         let is_first = ($s.a | columns | first) == "newname"
         [$in_a $old_gone $is_first]
     }
     input: {src: "a/x", dst: "a/newname^", store: {a: {x: "val", y: "other"}}}
     expected: [true true true]}

    {name: "ot-mv-newname-before"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x moved to a/newname, placed before y (columns: newname, y, z)
         let in_a = ($s.a | get -o newname) != null
         let old_gone = ($s.a | get -o x) == null
         let cols = ($s.a | columns)
         # newname should appear before y: find newname pos and y pos by scanning
         let newname_pos = ($cols | enumerate | where item == "newname" | first | get index)
         let y_pos = ($cols | enumerate | where item == "y" | first | get index)
         let newname_before_y = $newname_pos < $y_pos
         [$in_a $old_gone $newname_before_y]
     }
     input: {src: "a/x", dst: "a/newname^y", store: {a: {x: "val", y: "other", z: "more"}}}
     expected: [true true true]}

    {name: "ot-mv-basename-preserved"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x placed at head of a/ with key name x unchanged
         let in_a = ($s.a | get -o x) != null
         let is_first = ($s.a | columns | first) == "x"
         [$in_a $is_first]
     }
     input: {src: "a/x", dst: "a/^", store: {a: {y: "other", x: "val"}}}
     expected: [true true]}

    {name: "ot-mv-implicit-parent"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x moved to a/newname, head-inserted via bare single-seg "newname^"
         let in_a = ($s.a | get -o newname) != null
         let old_gone = ($s.a | get -o x) == null
         let is_first = ($s.a | columns | first) == "newname"
         [$in_a $old_gone $is_first]
     }
     input: {src: "a/x", dst: "newname^", store: {a: {y: "other", x: "val"}}}
     expected: [true true true]}

    {name: "ot-mv-no-leading-caret"
     iut: {|i| err-iut { ot-mv $i.src $i.dst $i.store } $i.frag}
     input: {src: "a/x", dst: "^b/y", store: {a: {x: "val"}, b: {z: "other"}}, frag: "not-found"}
     expected: true}

    {name: "ot-m-10-newname-head-inserts-into-dst-container"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x renamed to y and head-inserted into b/ using new b/y^ syntax
         let in_b = ($s.b | get -o y) != null
         let gone_from_a = ($s.a | get -o x) == null
         let is_first = ($s.b | columns | first) == "y"
         [$in_b $gone_from_a $is_first]
     }
     input: {src: "a/x", dst: "b/y^", store: {a: {x: "val"}, b: {z: "other"}}}
     expected: [true true true]}

    {name: "ot-m-11-newname-anchor-explicit-container"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x renamed to y and placed before z in b/ using b/y^z syntax
         let in_b = ($s.b | get -o y) != null
         let gone_from_a = ($s.a | get -o x) == null
         let cols = ($s.b | columns)
         let y_pos = ($cols | enumerate | where item == "y" | first | get index)
         let z_pos = ($cols | enumerate | where item == "z" | first | get index)
         let y_before_z = $y_pos < $z_pos
         [$in_b $gone_from_a $y_before_z]
     }
     input: {src: "a/x", dst: "b/y^z", store: {a: {x: "val"}, b: {z: "other", w: "more"}}}
     expected: [true true true]}

    {name: "ot-m-12-implicit-container-newname-head"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x renamed to newname, head-inserted into a/ via bare single-seg "newname^" (no slash)
         let in_a = ($s.a | get -o newname) != null
         let old_gone = ($s.a | get -o x) == null
         let is_first = ($s.a | columns | first) == "newname"
         [$in_a $old_gone $is_first]
     }
     input: {src: "a/x", dst: "newname^", store: {a: {y: "other", x: "val"}}}
     expected: [true true true]}

    {name: "ot-m-12b-implicit-anchor"
     iut: {|i|
         let s = (ot-mv $i.src $i.dst $i.store).store
         # a/x kept as x (basename), placed before y in a/ via bare "^y" (no slash, no rename)
         let in_a = ($s.a | get -o x) != null
         let old_gone_from_a = ($s.a | get -o x) != null
         let cols = ($s.a | columns)
         let x_pos = ($cols | enumerate | where item == "x" | first | get index)
         let y_pos = ($cols | enumerate | where item == "y" | first | get index)
         let x_before_y = $x_pos < $y_pos
         [$in_a $x_before_y]
     }
     input: {src: "a/x", dst: "^y", store: {a: {y: "other", z: "more", x: "val"}}}
     expected: [true true]}

    {name: "ot-m-13-self-move-errors"
     iut: {|i| err-iut { ot-mv $i.src $i.dst $i.store } $i.frag}
     input: {src: "a", dst: "a", store: {a: "val"}, frag: "illegal-mv"}
     expected: true}

    {name: "ot-m-14-containment-guard-dst-is-descendant-of-src-errors"
     iut: {|i| err-iut { ot-mv $i.src $i.dst $i.store } $i.frag}
     input: {src: "a", dst: "a/b", store: {a: {b: {}}}, frag: "illegal-mv"}
     expected: true}

    {name: "ot-m-15-bare-mv-nested-key-stays-in-own-container"
     iut: {|i|
         let s = (ot-mv $i.src "^" $i.store).store
         # task stays in done/, moves to head; not re-parented to root
         let still_in_done = ($s.done | get -o task) != null
         let not_at_root = ($s | get -o task) == null
         let is_first_in_done = ($s.done | columns | first) == "task"
         [$still_in_done $not_at_root $is_first_in_done]
     }
     input: {src: "done/task", store: {done: {x: "1", y: "2", task: "val"}}}
     expected: [true true true]}

    {name: "ot-m-16-bare-mv-root-key-stays-at-root"
     iut: {|i|
         let s = (ot-mv $i.src "^" $i.store).store
         # src is at root; bare ^ still works — reorders to head of root
         let val_ok = ($s | get -o c) == "3"
         let is_first = ($s | columns | first) == "c"
         [$val_ok $is_first]
     }
     input: {src: "c", store: {a: "1", b: "2", c: "3"}}
     expected: [true true]}

    {name: "ot-m-17-bare-caret-anchor-mv-within-src-container"
     iut: {|i|
         let s = (ot-mv $i.src "^x" $i.store).store
         # src/z reordered before x within src's parent (root), not re-parented
         # expected column order: z, x, y
         let cols = ($s | columns)
         [$cols]
     }
     input: {src: "z", store: {x: "1", y: "2", z: "3"}}
     expected: [["z" "x" "y"]]}

    # === List ===
    {name: "ot-l-01-ls-root-shows-branches-and-leaves"
     iut: {|i|
         let rows = ot-ls $i.store
         let branch = ($rows | where kind == "branch" | first)
         [($rows | length) $branch.key]
     }
     input: {store: {auth: {}, key: "val"}}
     expected: [2 "auth/"]}

    {name: "ot-l-02-ls-with-path-scopes-to-branch"
     iut: {|i| ot-ls $i.store "auth" | length}
     input: {store: {auth: {goal: "JWT", state: "ok"}, key: "val"}}
     expected: 2}

    {name: "ot-l-04-empty-store-returns-empty-list"
     iut: {|_| ot-ls {} | length}
     input: null
     expected: 0}

    # === Cat ===
    {name: "ot-c-03-cat-leaf-prints-value"
     iut: {|i| ot-cat $i.store $i.path}
     input: {store: {key: "val"}, path: "key"}
     expected: "val"}

    # === Cat Lock ===
    {name: "ot-cat-lock-01-set-get-levels"
     iut: {|i|
         let s0 = (ot-cat-lock-set "a" 0 $i.store).store
         let s1 = (ot-cat-lock-set "a" 1 $s0).store
         let s2 = (ot-cat-lock-set "a/child" 2 $s1).store
         [
             (ot-cat-lock-get "a" $s0).output
             (ot-cat-lock-get "a" $s1).output
             (ot-cat-lock-get "a/child" $s2).output
         ]
     }
     input: {store: {a: {child: {leaf: "x"}}}}
     expected: [0 1 2]}

    {name: "ot-cat-lock-02-reject-invalid-level"
     iut: {|i| err-iut { ot-cat-lock-set "a" 3 $i.store } $i.frag}
     input: {store: {a: {}}, frag: "invalid-cat-lock-level"}
     expected: true}

    {name: "ot-cat-lock-03-clear-returns-level-zero"
     iut: {|i|
         let locked = (ot-cat-lock-set "a" 2 $i.store).store
         let cleared = (ot-cat-lock-clear "a" $locked).store
         (ot-cat-lock-get "a" $cleared).output
     }
     input: {store: {a: {leaf: "x"}}}
     expected: 0}

    {name: "ot-cat-lock-04-max-subtree"
     iut: {|i|
         let s1 = (ot-cat-lock-set "a" 1 $i.store).store
         let s2 = (ot-cat-lock-set "a/child" 2 $s1).store
         let s3 = (ot-cat-lock-set "b" 1 $s2).store
         [
             (ot-cat-lock-max "" $s3).output
             (ot-cat-lock-max "a" $s3).output
             (ot-cat-lock-max "a/other" $s3).output
             (ot-cat-lock-max "b" $s3).output
         ]
     }
     input: {store: {a: {child: {leaf: "x"}, other: {note: "open"}}, b: {leaf: "y"}}}
     expected: [2 2 0 1]}

    {name: "ot-cat-lock-05-move-copy-preserves-branch-local-metadata"
     iut: {|i|
         let locked = (ot-cat-lock-set "src" 2 $i.store).store
         let moved = (ot-mv "src" "moved" $locked).store
         let copied = (ot-cp "moved" "copies/" $moved).store
         [
             (ot-cat-lock-get "moved" $copied).output
             (ot-cat-lock-get "copies/moved" $copied).output
             (ot-cat-lock-get "src" $copied).output
         ]
     }
     input: {store: {src: {leaf: "x"}, copies: {}}}
     expected: [2 2 0]}

    {name: "ot-cat-lock-06-normal-list-cat-hide-_sprig-cat_lock"
     iut: {|i|
         let root_locked = (ot-cat-lock-set "" 2 $i.store).store
         let branch_locked = (ot-cat-lock-set "a" 1 $root_locked).store
         let root_keys = (ot-ls $branch_locked | get key)
         let branch_keys = (ot-ls $branch_locked "a" | get key)
         let root_cat = (ot-cat $branch_locked | to json)
         let branch_cat = (ot-cat $branch_locked "a" | to json)
         [
             (not ($root_keys | any {|k| $k == "_sprig" or $k == "_sprig/"}))
             (not ($branch_keys | any {|k| $k == "_sprig" or $k == "_sprig/"}))
             (not ($root_cat | str contains "_sprig"))
             (not ($root_cat | str contains "cat_lock"))
             (not ($branch_cat | str contains "_sprig"))
             (not ($branch_cat | str contains "cat_lock"))
         ]
     }
     input: {store: {a: {leaf: "x"}, visible: "y"}}
     expected: [true true true true true true]}

    # === Copy — newname^ and newname^anchor forms ===
    {name: "ot-cp-newname-caret-explicit-container"
     iut: {|i|
         let s = (ot-cp $i.src $i.dst $i.store).store
         # a/x copied to b/newname, head-inserted; src still exists
         let in_b = ($s.b | get -o newname) != null
         let src_still_exists = ($s.a | get -o x) != null
         let is_first = ($s.b | columns | first) == "newname"
         [$in_b $src_still_exists $is_first]
     }
     input: {src: "a/x", dst: "b/newname^", store: {a: {x: "val"}, b: {z: "other"}}}
     expected: [true true true]}

    {name: "ot-cp-newname-caret-anchor-explicit-container"
     iut: {|i|
         let s = (ot-cp $i.src $i.dst $i.store).store
         # a/x copied to b/newname, placed before z; src still exists
         let in_b = ($s.b | get -o newname) != null
         let src_still_exists = ($s.a | get -o x) != null
         let cols = ($s.b | columns)
         let newname_pos = ($cols | enumerate | where item == "newname" | first | get index)
         let z_pos = ($cols | enumerate | where item == "z" | first | get index)
         let newname_before_z = $newname_pos < $z_pos
         [$in_b $src_still_exists $newname_before_z]
     }
     input: {src: "a/x", dst: "b/newname^z", store: {a: {x: "val"}, b: {z: "other", w: "more"}}}
     expected: [true true true]}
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
