// @ts-check
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

// Deployed on Vercel at https://tracelens.kyawzayartun.com (project root: site/).
export default defineConfig({
	site: 'https://tracelens.kyawzayartun.com',
	integrations: [
		starlight({
			title: 'tracelens',
			description:
				'Find where your Dart and Flutter app spends its time, starting with SQLite (Drift and sqflite).',
			logo: { src: './src/assets/logo.svg' },
			favicon: '/favicon.svg',
			customCss: ['./src/styles/custom.css'],
			social: [
				{ icon: 'github', label: 'GitHub', href: 'https://github.com/mixin27/tracelens' },
			],
			editLink: {
				baseUrl: 'https://github.com/mixin27/tracelens/edit/main/site/',
			},
			lastUpdated: true,
			sidebar: [
				{
					label: 'Start here',
					items: [
						{ label: 'Introduction', slug: 'start/introduction' },
						{ label: 'Drift', slug: 'start/drift' },
						{ label: 'sqflite', slug: 'start/sqflite' },
						{ label: 'Plain Dart and the CLI', slug: 'start/dart' },
					],
				},
				{
					label: 'Guides',
					items: [
						{ label: 'Traces and spans', slug: 'guides/traces' },
						{ label: 'DevTools tab', slug: 'guides/devtools' },
						{ label: 'Query plans', slug: 'guides/query-plans' },
						{ label: 'Isolates', slug: 'guides/isolates' },
						{ label: 'Watch streams', slug: 'guides/streams' },
					],
				},
				{
					label: 'Rules',
					items: [
						{ label: 'How findings work', slug: 'rules/overview' },
						{ label: 'Q01 Slow or dominant query', slug: 'rules/q01' },
						{ label: 'Q02 Possible N+1', slug: 'rules/q02' },
						{ label: 'Q03 Large or unbounded result', slug: 'rules/q03' },
						{ label: 'Q04 Table scan or temp B-tree', slug: 'rules/q04' },
						{ label: 'Configuration', slug: 'rules/configuration' },
					],
				},
				{
					label: 'Concepts',
					items: [
						{ label: 'What a timing means', slug: 'concepts/timing' },
						{ label: 'Privacy', slug: 'concepts/privacy' },
						{ label: 'Performance cost', slug: 'concepts/performance' },
						{ label: 'Limits and data loss', slug: 'concepts/limits' },
					],
				},
				{
					label: 'Reference',
					items: [
						{ label: 'Packages', slug: 'reference/packages' },
						{ label: 'LocalConfig', slug: 'reference/config' },
						{ label: 'CLI', slug: 'reference/cli' },
						{ label: 'Session file format', slug: 'reference/session-format' },
						{ label: 'VM service protocol', slug: 'reference/vm-protocol' },
						{ label: 'Compatibility', slug: 'reference/compatibility' },
					],
				},
			],
		}),
	],
});
