{{flutter_js}}
{{flutter_build_config}}

// Draw into #app (inside the iPhone's safe area) instead of the whole page.
_flutter.loader.load({
  onEntrypointLoaded: async function (engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine({
      hostElement: document.querySelector('#app'),
    });
    await appRunner.runApp();
  },
});
