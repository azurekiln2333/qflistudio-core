# Frontend Development Guidelines

> Best practices for frontend development in this project.

---

## Overview

This directory contains guidelines for frontend development. Fill in each file with your project's specific conventions.

---

## Guidelines Index

| Guide | Description | Status |
|-------|-------------|--------|
| [Mobile Files and Agents](./mobile-files-agents.md) | Share intake, external roots, session navigation, device metadata and explicit sync | Cloud verification pending |
| [Remote Control](./remote-control.md) | Route ownership, replay subscriptions, Herdr leases and host exit | Cloud verification pending |
| [GitHub Session](./github-session.md) | Token pair storage, single-use renewal, push and clone credentials | Hosted validation pending |
| [Git Hosts](./git-hosts.md) | Capability-based hosting interface, GitHub adapter, remote identity | Hosted validation pending |
| [Account Projects](./account-projects.md) | Account project list, merge rules, state of a copy on this device | Hosted validation pending |
| [Project Transfer](./project-transfer.md) | Shared .qsz ZIP transfer, native document providers, Home search and main-page headers | Implemented |
| [Offline Editor Analysis](./offline-editor-analysis.md) | Unsaved provider contract, bounded scheduling, diagnostic rendering and navigation | Implemented |
| [Offline Content](./offline-content.md) | Subject filters, saved metadata, bundled restoration, fixture import and shared tools sliver | Implemented |
| [Offline Workspace](./offline-workspace.md) | Multi-root tree/history and owner-aware ordered editor sessions | Implemented |
| [Saved Workspaces](./saved-workspaces.md) | Named workspace persistence and additions-only project picker | Implemented |
| [Embedded Agent](./embedded-agent.md) | Shared sidebar, session loading, composer and message actions | Implemented |
| [Agent Conversation UI](./agent-conversation-ui.md) | Shared timeline, local loading, exact identity and independent PC/tablet views | Hosted accepted at f1e3b5d; PR/main receipts in timeline task |
| [Offline Debugger](./offline-debugger.md) | Optional real provider contract, pause generations, bounded snapshots and cleanup | Contract; UI/provider acceptance pending |
| [Directory Structure](./directory-structure.md) | Module organization and file layout | To fill |
| [Component Guidelines](./component-guidelines.md) | Component patterns, props, composition | To fill |
| [Hook Guidelines](./hook-guidelines.md) | Custom hooks, data fetching patterns | To fill |
| [State Management](./state-management.md) | Local state, global state, server state | To fill |
| [Quality Guidelines](./quality-guidelines.md) | Code standards, forbidden patterns | To fill |
| [Type Safety](./type-safety.md) | Type patterns, validation | To fill |

---

## How to Fill These Guidelines

For each guideline file:

1. Document your project's **actual conventions** (not ideals)
2. Include **code examples** from your codebase
3. List **forbidden patterns** and why
4. Add **common mistakes** your team has made

The goal is to help AI assistants and new team members understand how YOUR project works.

---

**Language**: All documentation should be written in **English**.
