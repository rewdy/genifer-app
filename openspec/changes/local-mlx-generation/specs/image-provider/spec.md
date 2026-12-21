# Spec Delta

## MODIFIED Requirements

### Requirement: Provider-agnostic model registry and generation seam

The system SHALL isolate all backend-specific request and response formats behind a provider-agnostic interface that exposes model discovery, pricing lookup, image generation with streamed progress updates, and supported short text completion. Every discovered model SHALL expose a source classification (cloud or local), an availability state (such as ready, not downloaded, downloading, or unavailable), a globally unique stable identifier, a human-readable display name, and structured capability metadata. A request to an unknown, unavailable, or incompatible model SHALL fail explicitly before inference. Availability, errors, and credentials SHALL be isolated per provider. Local generation SHALL be routed only to its registered local MLX provider, with zero external provider cost, and SHALL never fall back to OpenRouter.

#### Scenario: Cloud models served through the registry

- **WHEN** the application runs with OpenRouter configured
- **THEN** discovered models are exposed with source set to cloud, availability set to ready, and capabilities derived from the provider metadata

#### Scenario: Future local models fit the same model contract

- **WHEN** a provider reports a model whose source is local and availability is not ready
- **THEN** the unified model representation carries that source and availability state without requiring changes to provider-neutral request fields

#### Scenario: Generation emits progress events

- **WHEN** a generation request starts against a cloud provider
- **THEN** the provider emits an indeterminate in-progress update before yielding the completed image result

#### Scenario: Missing cloud key does not block local models

- **WHEN** OpenRouter discovery or authorization fails while a local catalog or installation is available
- **THEN** the local provider remains available independently, with its own model identities and progress events

#### Scenario: Unknown local model fails without a cloud call

- **WHEN** a local model ID cannot be mapped to a qualified and installed checkpoint
- **THEN** the registry reports an actionable local error and sends no OpenRouter request

### Requirement: Discovery-driven capability reporting

The provider SHALL discover cloud model capabilities from provider-advertised parameter metadata rather than hardcoded model names, covering reference-image support (including optional min/max counts, accepted media types, and minimum dimensions when known), supported output formats, selectable aspect ratios, seed support, transparent background support, and animated GIF output support. Local capabilities SHALL be derived from the qualified model variant and installed runtime's supported operations, with explicit limits on qualified reference formats/counts and output configurations. Missing numeric bounds SHALL remain unknown rather than defaulting to zero. Where provider metadata lacks documented Recraft Styles input constraints, the OpenRouter provider SHALL apply the documented PNG/JPEG/WebP and 256x256 minimum dimensions for the four Recraft v4 Styles models (`recraft/recraft-v4-styles`, `recraft/recraft-v4-styles-pro`, `recraft/recraft-v4-styles-vector`, `recraft/recraft-v4-styles-pro-vector`).

#### Scenario: Capabilities parsed from advertised parameters

- **WHEN** model discovery reports `input_references`, `aspect_ratio`, `seed`, `output_format` including `gif`, and `background` including `transparent`
- **THEN** the model exposes all corresponding capabilities without referencing a hardcoded allowlist

#### Scenario: Unknown reference bounds remain unrestricted

- **WHEN** cloud discovery advertises reference support without numeric min/max bounds
- **THEN** reference images remain optional with no inferred upper bound

#### Scenario: Model without GIF or transparency advertises neither

- **WHEN** discovery omits `gif` from output formats and omits `transparent` from background values
- **THEN** the model reports neither animated GIF nor transparent background support

#### Scenario: Recraft Styles constraints applied

- **WHEN** discovery returns one of the four Recraft v4 Styles models
- **THEN** its capabilities include PNG, JPEG, and WebP as accepted reference media types with a 256x256 minimum resolution

#### Scenario: Local variant exposes only qualified controls

- **WHEN** a local checkpoint supports only prompt-based still-image generation with a seed and specific image sizes
- **THEN** it advertises those capabilities and does not advertise unqualified references, GIF, transparency, or SVG support
