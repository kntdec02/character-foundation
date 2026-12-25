class_name AppearanceAsset
extends Resource

## Static description of one appearance/equipment option. Instances are built
## in code by AppearanceManager; nothing here executes external content.

@export var id: StringName = &""
@export var slot: StringName = &""
@export var display_name: String = ""
@export var kind: StringName = &"authored"   # authored | test_original | none
@export var license: String = "MIT (Rosalie Blackwood project)"
@export var provenance: String = ""
## False for the fused Rosalie slots: equipping the current default is valid,
## but replacement/removal is rejected rather than breaking the character.
@export var replaceable: bool = false
@export var required_slot: bool = true
## Bone names the asset expects on the skeleton contract.
@export var required_bones: PackedStringArray = PackedStringArray()
## Mesh node names this asset owns (used for coverage/debug and validation).
@export var mesh_nodes: PackedStringArray = PackedStringArray()
## Procedural accessory generator ID (test accessories only).
@export var generator: StringName = &""
@export var color: Color = Color.WHITE
