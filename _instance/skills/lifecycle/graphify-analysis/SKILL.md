# Graphify Codebase AST Knowledge Graph Analysis

Use Graphify (`graphify` / `npx graphify`) to generate deterministic AST knowledge graphs of source code files.
This skill enables agents to inspect class inheritance, caller/callee relationships, module dependencies, and multi-file architecture before initiating refactoring tasks.

## Purpose

When tackling large codebases or multi-file refactoring tasks, reading every file sequentially wastes context tokens.
Graphify parses code ASTs and constructs structural dependency graphs.
Agents use this graph to identify affected files, trace function dependencies, and plan modifications safely.

## Usage Guidelines

1. **Check Availability**:
   Check if `graphify` CLI or `npx` is available on the system PATH.

2. **Generate Knowledge Graph**:
   Run `graphify` against the target source directory under `projects/{{appname}}`.
   ```bash
   npx graphify . --output graph.json
   ```

3. **Query Relationships**:
   Use the graph output to trace functions, classes, imports, and downstream dependencies.
   Focus modifications strictly on the node subgraphs impacted by the change.

4. **Token Saver**:
   Combine Graphify structural analysis with `rtk` execution logs for maximum context efficiency.
