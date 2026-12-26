## Rendering pipeline

See [GitHub](https://github.com/weihyo/mdlive.nvim) for setup and examples.

```mermaid
flowchart LR
  A[Markdown] -->|parse| B[Tree-sitter]
  B -->|diff| C[Extmarks]
```

| Feature | Style | Details |
| --- | --- | --- |
| Heading | codex | Keep markers in place |
| Table | booktabs | Wrap long cells |
| Diagram | meruni | Unicode flowcharts |
