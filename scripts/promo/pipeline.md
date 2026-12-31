## Rendering pipeline

[Meruni](https://github.com/weihyo/meruni) renders this Mermaid diagram.

```mermaid
flowchart LR
  A[Markdown] -->|parse| B[Tree-sitter]
  B -->|diff| C[Extmarks]
```

| Feature | Style | Details |
| --- | --- | --- |
| Heading | `codex` | Keep Markdown markers |
| Table | `booktabs` | Wrap cells to fit the window |
| Diagram | `meruni` | Draw Unicode flowcharts |
