# insight.nvim

An agent changes many files in one go. A diff shows every change but gives no
order and no reasons. Reading it takes effort, and review notes get lost.

insight.nvim opens a review tab in Neovim. It walks you through a change set
hunk by hunk and commit by commit. Each step has an explanation, written by your
agent or by the plugin's agent command. You mark hunks as reviewed, comment on
them and ask questions. All comments and answers go to one file, `review.md`.
You hand that file back to the agent.
