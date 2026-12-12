# Level 0 Specification

## Runtime GridMap tiles

The Level 0 GridMap supports runtime tile placement and removal through `add_tile` and
`remove_tile`. Placement resolves the MeshLibrary item by name and initializes any associated
Godot-owned light nodes. Replacing a cell removes its old tile's light nodes before placing the new
tile.

`remove_tile` takes only the horizontal cell coordinates and removes the lowest occupied cell in
that column on each call, allowing stacked tiles to be removed bottom-to-top. `init_tile` and
`deinit_tile` manage lighting by tile name and column; light-bearing names beginning with
`ceiling_light` are supported, and their lights are tracked by full cell coordinates so separate
heights do not share or duplicate a light.