# Menu and activity
The custom build shows a monochrome menu icon and details about indexing.

## Sub-features
Template icon, progress and pause state, activity window and folder details.

## How to get to it (user POV)
Use the menu bar, application menu or Settings → Folders → View Activity.

## Driving it with macOS
Preconditions: an isolated packaged custom app with a distinct defaults suite, indexDir, modelsDir and roots, verified to own its session. Follow the active Computer Use delegation rules. If a single-instance guard routes to the installed app, stop UI testing.
- Compare the icon in light and dark appearance with the original custom build. Open each entry point and confirm it displays the test roots.
- Add a synthetic note, observe activity, pause and resume during indexing and check that the new note becomes searchable. Capture the interaction and resulting state.
- Quit only the disposable instance and keep evidence outside its profile.

## Gotchas
Check the custom IndexActivity and crawler Swift tests separately. These tests and matching UI source files do not establish rendered behavior. Avoid changing live settings or stopping the installed app.
