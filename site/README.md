# tracelens docs site

Source of https://tracelens.kyawzayartun.com, built with
[Astro Starlight](https://starlight.astro.build). Pages are Markdown and MDX in
`src/content/docs/`; the sidebar is in `astro.config.mjs`.

```bash
npm ci
npm run dev       # http://localhost:4321
npm run build     # static output in dist/
```

Node 22.23.4 or newer.

## Deploying (Vercel)

- Root directory: `site`
- Framework preset: Astro (also set in `vercel.json`)
- Domain: `tracelens.kyawzayartun.com`

## Writing

- Keep pages accurate to the released API. Check names against the package
  source before documenting them.
- Screenshots in `src/assets/` use synthetic data only (the repository's
  `examples/dart_import_job --serve`).
- `docs/` at the repository root stays the design record (ADRs, roadmap);
  this site is the user guide.
