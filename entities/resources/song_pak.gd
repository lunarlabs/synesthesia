@tool

class_name SynRoadSongPak
extends Resource

const TEMP_SONG_DATA_PATH = "res://temp_song_data.zip"

static var _err = OK

@export var pak_name: String = "New SongPak"
@export var pak_banner_image: String = ""
@export var pak_default_cover: String = ""
@export var pak_songs: Array[SongData]
@export var pak_courses: Array[SynRoadCourse]


func export_pak(path: String):

    if pak_name.is_empty():
        push_error("Cannot export a pak with no name.")
        return ERR_CANT_CREATE
    if pak_songs.is_empty():
        push_error("Cannot export an empty pak.")
        return ERR_CANT_CREATE

    var writer = ZIPPacker.new()
    var err: Error = writer.open(path)
    if err != OK:
        return err

    var manifest: Dictionary = {
        "name": pak_name,
        "songs": [],
        "courses": [],
    }
    if FileAccess.file_exists(pak_banner_image):
        manifest["banner"] = "banner.png"
        writer.start_file("banner.png")
        var banner_file = FileAccess.open(pak_banner_image, FileAccess.READ)
        var banner_bytes = banner_file.get_buffer(banner_file.get_length())
        writer.write_file(banner_bytes)
        writer.close_file()
    if FileAccess.file_exists(pak_default_cover):
        manifest["default_cover"] = "cover.png"
        writer.start_file("cover.png")
        var cover_file = FileAccess.open(pak_default_cover, FileAccess.READ)
        var cover_bytes = cover_file.get_buffer(cover_file.get_length())
        writer.write_file(cover_bytes)
        writer.close_file()

    for song: SongData in pak_songs:
        var song_dir = song.resource_path.get_file().get_basename()
        manifest["songs"].append(song_dir)
        err = song.make_zip(TEMP_SONG_DATA_PATH)
        if err != OK:
            push_error("Could not create song zip for %s: %s" % [song_dir, err])
            writer.close()
            return err
        err = writer.start_file("songs".path_join(song_dir + ".zip"))
        if err != OK:
            push_error("Could not start song zip entry for %s: %s" % [song_dir, err])
            writer.close_file()
            writer.close()
            return err
        var song_zip_file = FileAccess.open(TEMP_SONG_DATA_PATH, FileAccess.READ)
        if not song_zip_file:
            err = FileAccess.get_open_error()
            push_error("Could not open temporary song zip file for %s: %s" % [song_dir, err])
            writer.close_file()
            writer.close()
            return err
        var song_zip_bytes = song_zip_file.get_buffer(song_zip_file.get_length())
        if song_zip_file.get_error() != OK:
            err = song_zip_file.get_error()
            push_error("Could not read temporary song zip file for %s: %s" % [song_dir, err])
            song_zip_file.close()
            writer.close_file()
            writer.close()
            return err
        err = writer.write_file(song_zip_bytes)
        if err != OK:
            push_error("Could not write song zip file for %s: %s" % [song_dir, err])
            song_zip_file.close()
            writer.close()
            return err
        song_zip_file.close()
        err = writer.close_file()
        if err != OK:
            push_error("Could not close song zip file for %s: %s" % [song_dir, err])
            writer.close()
            return err
            


    #TODO: Since we don't have course resource structures yet, skip em

    var manifest_json = JSON.stringify(manifest)
    writer.start_file("manifest.json")
    writer.write_file(manifest_json.to_utf8_buffer())
    writer.close_file()

    err = writer.close()

    return err

static func import_pak(path: String) -> SynRoadSongPak:
    const pak_directory = "user://song_paks/"
    const song_directory = "user://song/"
    const manifest_filename = "manifest.json"
    var result: SynRoadSongPak = SynRoadSongPak.new()
    
    var reader = ZIPReader.new()
    _err = reader.open(path)
    if _err != OK:
        return null
    
    var json_string = reader.read_file(manifest_filename).get_string_from_utf8()
    var parsed = JSON.parse_string(json_string)
    if typeof(parsed) != TYPE_DICTIONARY:
        push_error("Invalid manifest!")
        _err = reader.close()
        if _err == OK:
            _err = ERR_PARSE_ERROR
        return null
    var data = parsed as Dictionary
    result.pak_name = data.get("name", "") as String
    if result.pak_name.is_empty():
        push_error("Pak has no name!")
        _err = reader.close()
        if _err == OK:
            _err = ERR_INVALID_DATA
        return null
    var folder_name = result.pak_name.validate_filename()
    var folder_path = pak_directory.path_join(folder_name)
    DirAccess.make_dir_absolute(folder_path)



    return result
