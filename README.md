# Poietic Playground

**IMPORTANT:** Usable for small models by careful people. Early prototype. Somewhat stable.

An educational tool, a virtual laboratory for modelling and simulation of
dynamical systems using the [Stock and Flow](https://en.wikipedia.org/wiki/Stock_and_flow)
methodology.

Part of the [Open Poiesis](https://www.poietic.org) project.

![Poietic Playground prototype screenshot](Docs/images/poietic-playground-demo-screenshot.png?raw=true)

## Primers

The following literature is a good start with the methodology used in the playground:

- [Thinking In Systems: A Primer](https://www.goodreads.com/book/show/3828902-thinking-in-systems) by Donella Meadows
- [Business Dynamics: Systems Thinking and Modeling for a Complex World](https://www.goodreads.com/book/show/808680.Business_Dynamics?ref=nav_sb_ss_1_36) by John D. Sterman

## Prerequisites

Uses Swift programming language and requires SDL3 library.

- On MacOS: `brew install sdl3`
- On Linux: `apt-get install libsdl3-dev`

See SDL [installation instructions](https://github.com/libsdl-org/SDL/blob/main/INSTALL.md) for more details.

Install Swift:

- On MacOS: [Install Xcode](https://developer.apple.com/xcode/).
- On other platforms: [Install Swift](https://www.swift.org/getting-started/)

## Build and Run

The application needs its fonts fetched once before the first build:

    ./Scripts/fetch-resources
    swift build
    swift run

Once the resources are fetched, `swift build` is enough.

## Chat Agent

The Playground embeds a [Pi](https://github.com/earendil-works/pi-mono)
chatbot that can edit, validate and simulate designs through the Poietic MCP
server. Open it with `View > Show Chat` or `Cmd+Shift+C`. See
[Docs/PiChat.md](Docs/PiChat.md) for setup and configuration.

## See Also

- [Poietic Core](https://github.com/OpenPoiesis/poietic-core) – Model and design representation library
- [Poietic Flows](https://github.com/OpenPoiesis/poietic-flows) – Stock and Flow simulation library

## Contributing

_All humans are more than welcome to contribute to the project._

Read more in the [Contribution Policy](CONTRIBUTING.md) file.

## Authors

- [Stefan Urbanek](mailto:stefan.urbanek@gmail.com)

## Credits

This package includes code from the following libraries:

- [ImGui](https://github.com/ocornut/imgui)
- [ImGuiFD](https://github.com/Julianiolo/ImGuiFD)
- [stb](https://github.com/nothings/stb)
- [SDL3](https://libsdl.org)
