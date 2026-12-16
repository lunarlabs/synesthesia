@tool
extends Control

const LOOSE_SONGS_PATH: String = "user://song"
const PAKS_PATH := "user://song_paks"

var songs_in_paks: Dictionary[String, String] = {}
