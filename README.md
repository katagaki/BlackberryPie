# Blackberry pie

A 3D model of a lattice-topped blackberry pie fresh out of the oven, baked in a 246 mm fluted dish and served on a wooden board with a few loose blackberries.

[Download the USDZ](https://github.com/katagaki/BlackberryPie/raw/refs/heads/main/BlackberryPie.usdz) · [Download the sliced USDZ](https://github.com/katagaki/BlackberryPie/raw/refs/heads/main/BlackberryPieSliced.usdz) · [Model generator](Tools/PieForge/)

![A steaming blackberry pie on a round wooden board](Renders/hero.png)

## Detail views

| Crust | Filling |
| --- | --- |
| [![The woven lattice and crimped rim with coarse sugar](Renders/crust.png)](Renders/crust.png) | [![Jam and blackberries showing through the lattice](Renders/jam.png)](Renders/jam.png) |

These renders come from the Mac app, which adds the steam and studio lighting. The USDZ files carry the geometry and baked textures only.

## The first slice

A second model has a slice cut out and served on its own plate, with a baked animation of the knife cutting and carrying it across.

| Lifting | Plated |
| --- | --- |
| [![A slice lifted out of the pie on the knife, trailing jam](Renders/slice-lift.png)](Renders/slice-lift.png) | [![The slice on a cream plate with a small puddle of jam](Renders/slice-plated.png)](Renders/slice-plated.png) |

## Mac app

The [Mac folder](Mac/) is a native AppKit and SceneKit viewer for both models. It adds volumetric steam, and in Slice mode it plays the cut with crumbs, jam strands and drips.

![The Mac app showing the slice on its plate](Renders/slice-app.png)

## Source files

Both models are generated procedurally by [PieForge](Tools/PieForge/), a Swift command-line tool. Run `Tools/build-model.sh` to rebuild the USDZ files, and `xcodegen generate` to recreate the Xcode project.
