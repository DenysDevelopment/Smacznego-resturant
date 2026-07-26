// Liveness probe for the Docker HEALTHCHECK and the post-deploy smoke test.
// Deliberately does NOT touch Supabase: a DB blip must not make the container
// restart-loop. Database reachability is covered by the deploy smoke test,
// which also fetches a real menu page.
export const dynamic = 'force-dynamic'

export async function GET() {
  return Response.json(
    { ok: true, commit: process.env.GIT_SHA ?? 'unknown' },
    { headers: { 'Cache-Control': 'no-store' } },
  )
}
