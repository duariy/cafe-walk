# Café Walk

An iPhone app for study breaks. Say how long you have, and it plans a walk that stops at a café and brings you back to where you started.

<img src="demo.gif" width="300" alt="Planning a 30 minute walk in Café Walk, then switching to 45 and 60 minutes. Each time, the app lists three routes past different cafés and draws them on the map.">

*Waiting time is cut from this recording.*

## Why I made it

As a computing science student, two things get me through study breaks: a walk around the city to decompress and a fun drink. I wanted one app that could plan both in the time I have.

## What it does

- Starts from your location or any spot you tap on the map.
- Offers up to three loops for a 30, 45 or 60 minute walk, each past a café.
- Finds new routes when you change the time, and remembers the ones it already found.
- Opens walking directions to the café in Apple Maps.

## How it plans a loop

1. It finds nearby cafés with Apple Maps.
2. For each one, it forms a triangle: start, café, and a turning point placed so the sides add up to the right distance.
3. Apple Maps turns the triangle into real walking paths.
4. The app cuts out dead ends, measures how much of the walk repeats a street, and resizes the triangle if the time is off.
5. It lists routes within 15% of the time you asked for. If none fit, it shows the closest one and says so.

Apple Maps limits an app to 50 route lookups a minute, so the app paces its requests. If it already has a route to show, it stops there instead of making you wait, so a search right after another one may list only one or two. **Show different routes** looks for more.

## Run it

You need a Mac with Xcode and an iPhone or simulator on iOS 17 or later. Open `CafeWalk.xcodeproj`, choose a device and press Run. For a real iPhone, first pick your own team under **Signing & Capabilities**.

## Future improvements

The app doesn't do these yet. I plan to add them:

- Check that the café is open before suggesting it.
- Watch out for ice, poor lighting and construction along the route.
- Let you set your own walking pace. Right now it assumes 4.5 km/h.
- Include time to order and enjoy your drink.
- Find cafés that Apple Maps doesn't list.

## Privacy

The app has no server or accounts and saves nothing. Your start point goes to Apple Maps to find cafés and routes.

## Files

- `LoopPlanner.swift`: finds cafés and works out the loops
- `WalkModel.swift`: keeps track of the start, time and routes
- `ContentView.swift`: the map and controls
