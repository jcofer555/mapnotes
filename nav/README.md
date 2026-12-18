# Walk graphs

Each `<zone id>.nav` file is a walk graph that mapnotes uses to make the line to a
selected note follow walkable paths. They were made from the navmeshes in
LandSandBoat's [xiNavmeshes](https://github.com/LandSandBoat/xiNavmeshes) (the same
navmeshes the server uses to move monsters), by joining the navmesh polygons into
spots a few yalms across and recording which spots connect.

Because they are made from xiNavmeshes, these files are under the same license,
GNU GPL version 2 (see `LICENSE` in this folder).

## Format (little-endian)

| Part | Type |
|---|---|
| `"MNNV"`, version (2), node count N, edge count E | 4 bytes, uint32 x3 |
| node positions: X, Y (north), Z (height), in quarter yalms | int16 x3 per node |
| edge offsets | uint32 x (N + 1) |
| neighbors | uint16 x E |
| part id (connected area) per node | uint16 x N |
| size of that part per node | uint16 x N |
