# Roblox Build Game

A grid placement system for Roblox, made by **Amo1playz**.

Discord: `amo1playz_` · Roblox: `glitch441`

## Files

| File | What it does |
| --- | --- |
| [`src/shared/GridPlacement.luau`](src/shared/GridPlacement.luau) | The whole system: grid math, the client `Placement` class, the server checks and saving |
| [`src/server/BuildServer.server.luau`](src/server/BuildServer.server.luau) | Starts the server half and keeps the plot signs up to date |
| [`src/client/BuildClient.client.luau`](src/client/BuildClient.client.luau) | Connects the demo hotbar to `Placement` objects |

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

- `ReplicatedStorage.GridPlacement` is the ModuleScript. It makes its own `BuildRequest` RemoteEvent on the server.
- `ReplicatedStorage.BuildItems` holds one Model per item. Each has an invisible `Hitbox` part as its PrimaryPart that covers the whole item.
- `Workspace.Plots` holds one Model per plot. Each has a `Base` part as its PrimaryPart, a `Builds` folder and an `OwnerId` number attribute set to `0`.

## Demo

https://www.roblox.com/games/80292129684467

No open-source libraries are used, only Roblox's own API.
