---
name: vigil-visual
description: Makes a new look for the Vigil screen, which shows AI agents at work instead of a screensaver, or changes an existing one. Use when asked to "make a Vigil visual", "make a Vigil theme", "draw agents as a city / swarm / map", or «сделай визуал для Vigil», «хочу другую тему Vigil», «нарисуй агентов как город / рой / карту». For connecting new agents, use vigil-connect.
---

# Make a visual for Vigil

A visual is a folder with a web page that draws the agents. Vigil supplies the data itself, labels the agent under the cursor, and opens its chat. The screen stays on for hours, so it is more like a live wallpaper than a dashboard.

## 1. Find the instructions

```bash
V="$HOME/Library/Application Support/Vigil/vigil"; "$V" guide
```

Read the "Visual", "States" and "Rules" sections; they are not repeated here. If the file is missing, Vigil has never been launched: ask the person to open the app.

## 2. Agree on the concept

Start with what the person wants. If they named only a mood, pick an image yourself and state it in one sentence before you start. Make a table: what each of the seven states, a subagent, a forked chat, a project root, appearing, fading and waking up will become in this image. A state without a clear look means the image does not fit.

Don't copy ready-made visuals, but look at how they are built: the `visuals` folder next to the instructions.

## 3. Draw it

```bash
"$V" new visual my-visual
```

`vigil.graph` is enough almost always: the layout, camera, smooth transitions and mouse are ready, and only `draw` remains. Write from scratch only if the image does not fit a graph. Start with 2D canvas; if you need WebGL, take the kit from the "WebGL: the render kit" section instead of writing your own.

The most common mistakes:

- **Overload.** Background, decoration and movement on every agent conflict with the states. Make it, look at the screenshot with 40 agents, and remove everything without which the meaning is still clear.
- **No animations.** Switching the picture by `st` is not enough. Drive the look from smooth values: `grow`, `heat`, `ask`, `done`, `flash`, `dis`. Every event needs a short movement. Don't fade a new look over the old one; transform it: a sphere opens into a bowl, a bud turns into a flower. Example — `morph` in `visuals/porcelain/paint.js`.
- **A fork looks like a subagent.** A forked chat (`a.fork`) lives on its own: it stands next to the original, but its link must look clearly different. Find an image for it in your visual's world: in Porcelain it is a row of beads, in Nodes a glass neck, in Garden a strawberry runner. A dashed line does not fit everywhere.
- **The project root looks like an agent.** `a.hub` is not an agent: it only holds the project's chats together. Give it its own material or color that no state uses, and let it dim when everyone has finished. In Nodes it is a ball of its own color, in Porcelain a blue one, in Garden a stump.
- **Finished agents shout.** There are the most of them on screen, so they must recede into the background.
- **Links on top of agents.** Draw all the links first, then all the agents, and end a link at the edge if the agent is transparent or almost faded.
- **Scale.** With 1500 agents, each one takes only a few points: a colored dot is enough for it, and a thin line for the links.
- **Speed.** Full-screen effects are expensive. Compute blur on a small image and stretch it up; draw a static background once.
- **Glowing squares around soft shapes in WebGL.** The kit's blending expects premultiplied alpha: output `vec4(color * a, a)`.

## 4. Check by eye and by command

```bash
"$V" shot my-visual --out 1.png --agents 1
"$V" shot my-visual --out 40.png --agents 40
"$V" shot my-visual --out 1500.png --agents 1500
"$V" check my-visual
"$V" demo --visual my-visual --check --out life.mp4
```

Open the screenshots and look yourself: `check` cannot tell whether it looks good. From the 40-agent screenshot, you should be able to tell in a second who is waiting for the person, who is working, and who has finished. Find a fork in it too: it must not be mistaken for a subagent. Check this again with 150 agents, where everything is smaller. Speed is measured together with the graphics card, so anything else drawing at that moment inflates the numbers: check one visual at a time, and with Vigil's own screen closed (Esc; the app may stay in the menu bar). If a frame is over the limit, run the check once more before optimizing.

Show the person the 40-agent screenshot and tell them how to turn it on: Vigil menu → **Visual**.
