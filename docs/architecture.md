# Repository architecture

This repository separates public engineering material from local authentication data.

```mermaid
flowchart LR
    A[README and engineering notes] --> B[Public GitHub repository]
    C[Repository verification scripts] --> B
    D[Protected local account record] --> E[Local Git and SSH configuration]
    E --> B
    D -. secrets stay local .-> F[Not committed]
```

The protected account record and private keys stay outside the repository. Verification scripts inspect the public repository contents without reading or printing secret values.
