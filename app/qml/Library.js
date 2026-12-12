.pragma library
.import QtQuick.LocalStorage 2.15 as Storage

function database() {
    var db = Storage.LocalStorage.openDatabaseSync("Loopframe", "1.0", "Коллекция роликов", 1048576)
    db.transaction(function(tx) {
        tx.executeSql("CREATE TABLE IF NOT EXISTS clips (id TEXT PRIMARY KEY NOT NULL, url TEXT NOT NULL, creator TEXT NOT NULL, saved_at INTEGER NOT NULL)")
    })
    return db
}

function list() {
    var entries = []
    database().readTransaction(function(tx) {
        var result = tx.executeSql("SELECT id, url, creator FROM clips ORDER BY saved_at DESC, rowid DESC")
        for (var i = 0; i < result.rows.length; ++i)
            entries.push(result.rows.item(i))
    })
    return entries
}

function add(clip) {
    database().transaction(function(tx) {
        tx.executeSql("INSERT OR IGNORE INTO clips (id, url, creator, saved_at) VALUES (?, ?, ?, ?)",
                      [clip.id, clip.url, clip.creator, Date.now()])
        if (clip.creator)
            tx.executeSql("UPDATE clips SET url = ?, creator = ? WHERE id = ? AND creator = ''",
                          [clip.url, clip.creator, clip.id])
    })
}

function remove(id) {
    database().transaction(function(tx) {
        tx.executeSql("DELETE FROM clips WHERE id = ?", [id])
    })
}
