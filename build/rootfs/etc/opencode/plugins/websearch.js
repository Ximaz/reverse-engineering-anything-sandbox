// Web search through the operator's own SearXNG server (or anything answering its JSON API).
// Without WEB_SEARCH_URL there is no provider, and opencode does not offer the tool to the model.
export default {
  id: "custom-websearch",
  async setup(ctx) {
    const base = process.env.WEB_SEARCH_URL
    if (!base) return
    await ctx.websearch.transform((editor) =>
      editor.add({
        id: "custom",
        name: "Custom (WEB_SEARCH_URL)",
        async execute({ query }, { signal }) {
          const url = new URL("search", base.replace(/\/*$/, "/"))
          url.search = new URLSearchParams({ q: query, format: "json" })
          const response = await fetch(url, { signal: AbortSignal.any([signal, AbortSignal.timeout(25_000)]) })
          if (!response.ok) throw new Error(`Web search server answered HTTP ${response.status}`)
          const { results } = await response.json()
          return results.slice(0, 8).map((r) => {
            const published = Date.parse(r.publishedDate ?? "")
            return {
              url: r.url,
              ...(r.title && { title: r.title }),
              ...(r.content && { content: r.content }),
              time: Number.isFinite(published) ? { published } : {},
            }
          })
        },
      }),
    )
  },
}
