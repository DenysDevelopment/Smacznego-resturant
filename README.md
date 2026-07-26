This is a [Next.js](https://nextjs.org) project bootstrapped with [`create-next-app`](https://nextjs.org/docs/app/api-reference/cli/create-next-app).

## CI/CD

Every pull request runs lint, type check, unit tests, a production build, a
from-scratch replay of the Supabase migrations, and a dependency audit. Merging
to `main` builds a Docker image, pushes it to GHCR, applies migrations to the
production database and releases it to the VPS with an automatic rollback if the
new container doesn't come up. Setup, secrets and the rollback procedure:
[`docs/deployment.md`](docs/deployment.md).

## Auth notes

Admin/courier sessions are stateless HMAC cookies signed with `AUTH_SECRET`
(7-day TTL). There is no per-session revocation: to force-logout everyone
(e.g. after a leaked passcode), rotate `AUTH_SECRET` and restart the app.
Login and order creation are rate-limited in-memory per server process.

## Getting Started

First, run the development server:

```bash
npm run dev
# or
yarn dev
# or
pnpm dev
# or
bun dev
```

Open [http://localhost:3000](http://localhost:3000) with your browser to see the result.

You can start editing the page by modifying `app/page.tsx`. The page auto-updates as you edit the file.

This project uses [`next/font`](https://nextjs.org/docs/app/building-your-application/optimizing/fonts) to automatically optimize and load [Geist](https://vercel.com/font), a new font family for Vercel.

## Learn More

To learn more about Next.js, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.

You can check out [the Next.js GitHub repository](https://github.com/vercel/next.js) - your feedback and contributions are welcome!

## Deploy on Vercel

The easiest way to deploy your Next.js app is to use the [Vercel Platform](https://vercel.com/new?utm_medium=default-template&filter=next.js&utm_source=create-next-app&utm_campaign=create-next-app-readme) from the creators of Next.js.

Check out our [Next.js deployment documentation](https://nextjs.org/docs/app/building-your-application/deploying) for more details.
