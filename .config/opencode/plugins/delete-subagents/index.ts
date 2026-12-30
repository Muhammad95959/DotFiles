export default {
  id: 'delete-subagents',
  async setup(ctx) {
    await ctx.command.transform((editor) => {
      editor.add({
        name: 'delete-subagents',
        description: 'Delete all subagent sessions spawned by the current session',
        execute: async ({ sessionID }) => {
          const children = await listChildren(ctx, sessionID);
          let deleted = 0;
          for (const child of children) {
            try {
              await ctx.session.remove({ sessionID: child.id });
              deleted++;
            } catch (error) {
              console.error(`[delete-subagents] failed to delete ${child.id}`, error);
            }
          }
          console.info(`[delete-subagents] deleted ${deleted}/${children.length} subagent sessions of ${sessionID}`);
        },
      });
    });
  },
};

async function listChildren(ctx, parentID) {
  const children = [];
  let cursor;
  for (;;) {
    const page = await ctx.session.list(cursor ? { cursor } : { parentID, limit: 100 });
    children.push(...page.data);
    const next = page.cursor?.next;
    if (!next) break;
    cursor = next;
  }
  return children;
}
