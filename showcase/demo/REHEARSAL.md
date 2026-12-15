# Orbit turbine

The original Stageshow device-pair demo provided the Act timing and responsive scaffold. The new composition devotes the whole stage to a Three.js viewport. The browser frame and phone have been removed. The scene loads the same Turbine.glb that visitors can open in the web viewer.

The first frame shows the shaded assembly. Play spins the rotor within a fixed housing, followed by a short wireframe inspection and a return to material shading. A pointer or keyboard action gives the visitor control. The compact view moves the axis indicator above the mode selector. The static poster remains when WebGL is unavailable.

The Stageshow film rehearsal passed at 390 and 1360 px. We adjusted edge insets, the axis drawing bounds and the transition between play and pause. The software WebGL capture skipped frames. The contact sheets show the distinct states, but do not establish hardware frame rate or continuous motion quality.

Serve the built page from the repository root as described in the README. Run `node showcase/check.mjs` with the local site on port 5199, or set ORBIT_URL to the public origin. This covers 16 widths, keyboard orbit, shading changes, playback, the standalone turbine link, Turkish and English UI, and the no-WebGL fallback.
