# image-provider Specification

## Purpose

Defines the provider-agnostic model discovery, pricing, generation progress, reference validation, and text-completion contracts along with the OpenRouter backend implementation so additional local providers can be added without modifying UI workflows.

## Requirements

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

### Requirement: Reference image validation

Before submitting a generation request, the system SHALL validate every attached reference image by inspecting its header without performing a full raster decode. Validation SHALL enforce a 20 MiB per-image cap, confirm the bytes decode as a supported image format (PNG, JPEG, GIF, or WebP), match any declared media type, verify per-model allowed media types and minimum width/height when specified, and enforce advertised minimum/maximum reference counts (checking the minimum only at submission time).

#### Scenario: Oversized reference rejected

- **WHEN** an attached reference image exceeds 20 MiB
- **THEN** validation fails with an actionable input error before any network request is made

#### Scenario: Unsupported or corrupt bytes rejected

- **WHEN** an attached file cannot be identified as a valid PNG, JPEG, GIF, or WebP image from its header
- **THEN** validation fails with an actionable input error

#### Scenario: Minimum count checked on submission

- **WHEN** a model requires at least one reference image and none are attached
- **THEN** submission fails with a message indicating how many reference images are required

#### Scenario: Maximum count enforced immediately

- **WHEN** a model allows at most N reference images and the user attaches more than N
- **THEN** validation fails with a message indicating the maximum allowed count

### Requirement: OpenRouter generation, guards, and error mapping

The OpenRouter provider SHALL call `GET /images/models` (cached in memory for 5 minutes), `GET /images/models/{id}/endpoints` for pricing, `POST /images` with `n=1`, and `POST /chat/completions` for short text naming, using a Bearer token `Authorization` header. It SHALL strip `output_format: "gif"` for models without animated GIF support, strip `background: "transparent"` for models without transparency support, and ensure transparency and GIF output are never requested simultaneously. It SHALL decode base64 image payloads, preserve native SVG output bytes and `image/svg+xml` media type verbatim, capture reported cost and seed when present, honor task cancellation promptly, and classify auth (401/403), missing API key, insufficient credit (402), bad gateway/empty response (502), invalid references, cancellation, and general errors distinctly.

#### Scenario: Successful image generation

- **WHEN** a valid generation request succeeds with base64 image data, media type, and usage cost
- **THEN** the provider returns the decoded bytes, reported media type, actual USD cost, and optional provider-reported seed

#### Scenario: SVG output preserved natively

- **WHEN** OpenRouter returns media type `image/svg+xml`
- **THEN** the provider returns the unmodified SVG bytes and `image/svg+xml` media type without rasterizing

#### Scenario: Unsupported GIF or transparency stripped

- **WHEN** a request specifies GIF output or transparent background for a model that does not advertise support
- **THEN** the provider omits the unsupported field before sending the HTTP request

#### Scenario: Auth and credit errors classified

- **WHEN** OpenRouter responds with HTTP 401/403 or HTTP 402
- **THEN** the provider surfaces distinct authentication or insufficient-credit failures rather than a generic retryable error

#### Scenario: Request cancellation aborts network call

- **WHEN** the caller cancels an in-flight discovery, pricing, generation, or text request
- **THEN** the underlying HTTP request is aborted promptly and surfaces a cancellation outcome

### Requirement: Non-fatal pricing classification

The provider SHALL classify each model's `output_image` pricing lines across endpoints and resolution tiers into one of: free (all output-image lines are zero), per-image (lowest USD cost), tiered per-image (lowest USD cost across resolution variants), per-token, or unknown. Pricing failures MUST be treated as non-fatal ("unknown") and MUST NOT block model discovery or image generation.

#### Scenario: Per-image and tiered pricing

- **WHEN** a model has `image` or `megapixel` output-image lines, with or without resolution variants
- **THEN** the lowest USD amount is reported as per-image or tiered per-image respectively

#### Scenario: Per-token or free model

- **WHEN** a model only bills per token, or every output-image line costs zero
- **THEN** the provider classifies it as per-token or free accordingly

#### Scenario: Pricing endpoint error is non-fatal

- **WHEN** fetching pricing for a model fails or is cancelled
- **THEN** that model displays no misleading price and remains selectable for generation

### Requirement: Short text completion for smart filenames

The provider SHALL support generating a concise, filename-safe text description via `POST /chat/completions` for a configured text model, honoring cancellation and treating errors as non-fatal so callers can fall back to timestamped filenames.

#### Scenario: Text completion succeeds

- **WHEN** smart filename generation invokes text completion with a valid model and prompt
- **THEN** the provider returns the trimmed completion text

#### Scenario: Text completion fails

- **WHEN** the text completion endpoint errors or times out
- **THEN** the caller receives an error it can ignore and falls back to a timestamped name
