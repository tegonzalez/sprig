# File I/O and locking only. No path logic.

use ./nu-lib/lib/flock.nu *

# Run a read-modify-write closure under an exclusive lock on the store file.
# The closure receives the current store and must return the new store.
export def store-transaction [f: closure] {
    with-lock (store-path) 10000 $f
}

export def store-load [] {
    let path = (store-path)
    if not ($path | path exists) {
        return {}
    }
    try { open --raw $path | from json } catch {|e| error make {msg: $"store-load: parse error in ($path): ($e.msg)"} }
}

export def store-save [store: record] {
    let path = (store-path)
    let tmp = $"($path).tmp.(random chars --length 8)"
    $store | to json --indent 2 | save --force $tmp
    mv --force $tmp $path
}

export def store-path [] {
    if ($env | get --optional SPRIG_STORE | is-not-empty) {
        $env.SPRIG_STORE
    } else {
        ".sprig.json"
    }
}
