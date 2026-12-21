# Spec Delta

## MODIFIED Requirements

### Requirement: macOS-native storage locations and separation

The system SHALL store app-owned data under `~/Library/Application Support/Genifer/`, keeping user settings, remembered app state (last source, last model per source, last aspect ratio, last transparent background, favorites), the pricing cache (24-hour TTL), and generation history in separate files. Local model weights, installation metadata, and managed runtime data SHALL be held in distinct app-owned locations. The system SHALL store the OpenRouter API key and optional Hugging Face access token exclusively in the macOS Keychain. Missing, corrupt, or schema-mismatched state, pricing cache, or history files SHALL degrade cleanly to empty defaults rather than preventing launch. Previously saved cloud-only state and history SHALL remain readable.

#### Scenario: Fresh launch initializes cleanly

- **WHEN** the app launches and `~/Library/Application Support/Genifer/` does not yet exist
- **THEN** the app starts without error and creates the directory when persisting data

#### Scenario: API key stored in Keychain only

- **WHEN** the user saves an OpenRouter API key or Hugging Face access token in Settings
- **THEN** the credential is stored in the macOS Keychain and never written into settings, state, or history files

#### Scenario: Corrupt cache or state file ignored gracefully

- **WHEN** the state, pricing cache, or history file is unreadable, invalid JSON, or carries an unrecognized schema version
- **THEN** the app starts cleanly with empty defaults for that file

#### Scenario: Remembered state updates preserve sibling fields

- **WHEN** the app updates one remembered field such as favorites
- **THEN** other remembered fields such as last source, per-source model selection, aspect ratio, and transparency preference remain intact

#### Scenario: Existing cloud-only state migrates

- **WHEN** a user upgrades from the cloud-only version with remembered model, favorites, settings, and history
- **THEN** the last model is treated as the OpenRouter selection, cloud settings and prior history remain readable, and Local can be used independently

### Requirement: Native Settings window with validation and live apply

The system SHALL provide a native macOS Settings window accessible via `Cmd+,` exposing OpenRouter API key (with save/clear status), optional Hugging Face read access token (with save/clear status and link to obtain one), save location (defaulting to `~/Pictures/genifer`, with folder picker and tilde expansion), auto-open generated images toggle, history enabled toggle, smart filenames toggle, and filename text model identifier (with a link to browse OpenRouter models). The Settings window SHALL show local storage usage and reveal the app-owned model directory. Save-location changes SHALL be verified as creatable and writable before being saved; invalid paths SHALL be rejected while preserving the prior valid value. Valid changes SHALL take effect immediately for the current session without restarting.

#### Scenario: Settings edits apply immediately

- **WHEN** the user changes the save location, auto-open toggle, history toggle, smart filenames toggle, or filename model to a valid value
- **THEN** the new value persists and applies to the very next generation in the same session

#### Scenario: Unwritable save location rejected

- **WHEN** the user specifies a save location that cannot be created or written
- **THEN** Settings displays an actionable error, keeps the previous save location active, and does not persist the invalid path

#### Scenario: OpenRouter models reference available

- **WHEN** the user views the filename model setting
- **THEN** a clickable link to the OpenRouter models page is provided

#### Scenario: API key update refreshes model discovery

- **WHEN** the user adds or replaces the OpenRouter API key in Settings
- **THEN** the app updates Keychain and allows or triggers refreshing the OpenRouter model list immediately without clearing the local catalog or its selected model

#### Scenario: Hugging Face token is independent

- **WHEN** the user saves or clears the Hugging Face read token
- **THEN** Genifer updates that credential in Keychain for subsequent download requests while retaining OpenRouter credentials and installed models

## REMOVED Requirements

### Requirement: Skip-able first-run onboarding

**Reason**: Provider-specific empty states make both the main window and Local browser available immediately. Modal OpenRouter onboarding would unnecessarily block local-only users.

**Migration**: Existing settings, credentials, and history are preserved. The historical onboarding-completed field is ignored for controlling app launch, and the user can configure credentials from the relevant provider pane or Settings.

## ADDED Requirements

### Requirement: Non-blocking provider setup on first launch

The app SHALL open directly into the studio regardless of whether either provider credential or a local runtime has been configured. OpenRouter SHALL require authentication only for its own discovery and generation. Local SHALL support public catalog discovery, runtime setup, and ungated model downloads without either credential. Gated model downloads SHALL offer their own Hugging Face authentication or access recovery flow. History SHALL remain accessible without either credential.

#### Scenario: Launch with no credentials

- **WHEN** the user opens Genifer for the first time without API keys or tokens
- **THEN** the main window and source switcher are visible immediately, OpenRouter offers `Set API Key…`, and Local and History are accessible

#### Scenario: Save an OpenRouter key from its empty state

- **WHEN** the user follows the OpenRouter connection action and saves a valid key
- **THEN** OpenRouter discovery begins, with the existing draft and local model state preserved

#### Scenario: Relaunch with neither provider configured

- **WHEN** the app is relaunched without either credential
- **THEN** no blocking onboarding sheet appears
