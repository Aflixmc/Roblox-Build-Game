# Roblox Build Game

A grid placement system for Roblox, made by **Amo1playz**.

Discord: `amo1playz_` · Roblox: `glitch441`

## File

[`src/GridPlacement.luau`](src/GridPlacement.luau) is the whole system in one Script: grid math, the client `Placement` class, the demo hotbar, the server checks and saving.

## How it works

- Every frame the client casts a ray from the mouse onto the player's plot, snaps the hit to a 2 stud grid in the plot's own space and glides a see-through ghost there with a frame rate independent lerp.
- R turns the item in 90 degree steps. The ghost is green when the spot is inside the plot, in range and free (checked with `GetPartBoundsInBox`), and red when it isn't.
- Clicking sends the item name and the snapped CFrame through one RemoteEvent. The server runs that CFrame back through the same grid math and only accepts it if it comes out unchanged, then checks the item, the plot, the range, overlaps, a cooldown and a build cap on its own.
- Builds can be moved or deleted. They save per player with `DataStoreService`, stored relative to the plot, so they load onto whichever plot the player gets next time.

## Controls

| Action | Keyboard and mouse | Controller |
| --- | --- | --- |
| Pick an item, Move or Delete | Click it on the bar | |
| Place, pick up, delete | Left click | R2 |
| Rotate | R | Y |
| Stop building | Q | B |

## Place setup

- The same Script sits in two places: `ServerScriptService.GridPlacement` with `RunContext` set to Server, and `ReplicatedStorage.GridPlacement` with `RunContext` set to Client. The server copy makes the `BuildRequest` RemoteEvent in ReplicatedStorage.
- `ReplicatedStorage.BuildItems` holds one anchored Model per item (Crate, Wall, Table). Each model's pivot sits at the centre of its bounding box, and that box is the item's footprint on the grid.
- `Workspace.Plots` holds the plot Model. It has a `Base` part as its PrimaryPart, a `Builds` folder and an `OwnerId` number attribute set to `0`.
- `StarterGui.BuildHud` is the hotbar. Each button has a `Mode` attribute (Place, Move or Delete), and item buttons also have an `Item` attribute.

## Demo

https://www.roblox.com/games/80292129684467

No open-source libraries are used, only Roblox's own API.
