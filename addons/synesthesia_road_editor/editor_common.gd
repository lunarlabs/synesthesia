@tool

class_name SynRoadEditorPlugin
extends Object

const LOOSE_SONGS_PATH: String = "user://song"
const PAKS_PATH := "user://song_paks"

static func get_song_dict() -> Dictionary[String, PackedStringArray]:
    var result: Dictionary = {}
    var packs = [""]

    packs.append_array(_list_subdirs(PAKS_PATH))
    for pack in packs:
        var current_path = LOOSE_SONGS_PATH if pack.is_empty() else PAKS_PATH.path_join(pack)
        result[pack] = _list_subdirs(current_path)

    return result

static func get_flat_song_list() -> PackedStringArray:
    var result: Array[String] = []
    var song_dict := get_song_dict()

    for pack in song_dict.keys():
        var pack_prefix = "" if pack.is_empty() else pack + "/"
        for song in song_dict[pack]:
            result.append(pack_prefix + song)

    return PackedStringArray(result)

static func _list_subdirs(path: String) -> PackedStringArray:
    var result := PackedStringArray()
    var dir = DirAccess.open(path)
    if not dir:
        return result
    dir.list_dir_begin()
    var entry = dir.get_next()
    while entry != "":
        if dir.current_is_dir() and not entry.begins_with("."):
            result.append(entry)
        entry = dir.get_next()
    dir.list_dir_end()
    return result

static func _find_resource_filename(folder_path: String) -> String:
    var result := ""
    var found := false
    var dir = DirAccess.open(folder_path)
    if not dir:
        return ""
    for file in dir.get_files():
        if file.get_extension() == "tres":
            if found:
                # More than one tres in the folder. It's probably not a song or pack.
                return ""
            result = file
            found = true
            
    return result