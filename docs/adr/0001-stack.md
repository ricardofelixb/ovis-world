# 0001. Keep rendering and host access in separate processes

Accepted for the desktop slice.

Godot 4.8-stable runs the Forward+ game. Pin the editor and templates together because the distribution package can lag the release. Typed GDScript keeps iteration in the editor, and the parser rejects untyped declarations and unsafe operations. Introduce C++ only if profiling identifies a bottleneck that needs native code.

The Bun companion uses strict TypeScript so it can consume the Ovis SDK directly. Only the companion handles host credentials. The game owns its lifecycle and exchanges model updates and actions over a versioned loopback WebSocket. Keep OS-specific code in `game/platform/` and `companion/src/platform/`.
