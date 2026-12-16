# Licensing

Arclet is free and open source. Different parts carry different licences, so that the system
stays open while games can be released under any licence their authors choose.

The Studio application code, simulator, engine snapshot and loader support here
are [GPL-3.0-or-later](LICENSE). The original SDK console adapter now located
in arclet_studio/devconsole.py retains its [MIT notice](LICENSE-SDK).
The game-module exception below comes from the
[original licensing terms](https://github.com/ostapyrih/Arclet/blob/de28d31aa0ac79bb64db90d1bc6cc7ef8fac8d29/LICENSING.md).
Paths below refer to the original tree.

## Games are not covered by the GPL

A game talks to the system only through the `SystemApi` function table defined in
`engine/include/arclet/system_api.h` (MIT), and is linked only with MIT code from `sdk/`.
As an additional permission under section 7 of the GPL-3.0, the Arclet contributors state that
a game module (`.arc`) that uses Arclet only through that interface is not a work based on
Arclet OS, Arclet Engine or Arclet Studio, even when the system loads it into memory and runs it,
and even when the simulator compiles it together with the engine for local testing.
Game authors may license their games however they like, including as closed source.

## Contributing

By sending a contribution you agree that it is licensed under the licence of the part it
changes, as listed above.
