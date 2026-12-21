# storage-and-settings Specification

## Purpose

Manages macOS-native persistence for user settings, API credentials, remembered app state, daily pricing cache, and generation history, along with a native Settings window and skip-able first-run onboarding.

## Requirements

### Requirement: macOS-native storage locations and separation

The system SHALL store app-owned data under `~/Library/Application Support/Genifer/`, keeping user settings, remembered app state (`last_model`, `last_aspect_ratio`, `last_transparent_background`, `favorites`), the pricing cache (24-hour TTL), and generation history in separate files. The system SHALL store the OpenRouter API key exclusively in the macOS Keychain rather than in plaintext files on disk. Missing, corrupt, or schema-mismatched state, pricing cache, or history files SHALL degrade cleanly to empty defaults rather than preventing launch.

#### Scenario: Fresh launch initializes cleanly

- **WHEN** the app launches and `~/Library/Application Support/Genifer/` does not yet exist
- **THEN** the app starts without error and creates the directory when persisting data

#### Scenario: API key stored in Keychain only

- **WHEN** the user saves an OpenRouter API key in onboarding or Settings
- **THEN** the key is stored in the macOS Keychain and never written into settings, state, or history files

#### Scenario: Corrupt cache or state file ignored gracefully

- **WHEN** the state, pricing cache, or history file is unreadable, invalid JSON, or carries an unrecognized schema version
- **THEN** the app starts cleanly with empty defaults for that file

#### Scenario: Remembered state updates preserve sibling fields

- **WHEN** the app updates one remembered field such as favorites
- **THEN** other remembered fields such as last model, aspect ratio, and transparency preference remain intact

### Requirement: Skip-able first-run onboarding

When the user launches the app for the first time with no saved OpenRouter API key and has not dismissed onboarding, the system SHALL present an onboarding flow explaining how to connect OpenRouter. The user SHALL be able to either save an API key (stored in Keychain) or explicitly skip setup to enter the main window without a key (supporting future local-only usage). After saving or skipping, onboarding SHALL NOT automatically reappear on subsequent launches.

#### Scenario: First run presents onboarding

- **WHEN** the app launches for the first time with no stored API key
- **THEN** onboarding is shown with an API key input field and options to save or skip for now

#### Scenario: Save key proceeds into model discovery

- **WHEN** the user enters a non-empty API key and continues
- **THEN** the key is saved to Keychain, onboarding closes, and the app loads OpenRouter models

#### Scenario: Skip closes onboarding without blocking app launch

- **WHEN** the user chooses to skip API key setup
- **THEN** onboarding is dismissed, remembered as completed, and the main window shows a clear prompt to add a key in Settings before using cloud models

#### Scenario: Subsequent launch skips onboarding

- **WHEN** onboarding was already completed or skipped on a prior launch
- **THEN** the app opens straight to the main studio window

### Requirement: Native Settings window with validation and live apply

The system SHALL provide a native macOS Settings window accessible via `Cmd+,` exposing: OpenRouter API key (with save/clear status), save location (defaulting to `~/Pictures/genifer`, with folder picker and tilde expansion), auto-open generated images toggle, history enabled toggle, smart filenames toggle, and filename text model identifier (with a link to browse OpenRouter models). Save-location changes SHALL be verified as creatable and writable before being saved; invalid paths SHALL be rejected while preserving the prior valid value. Valid changes SHALL take effect immediately for the current session without restarting.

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
- **THEN** the app updates Keychain and allows or triggers refreshing the model list immediately

### Requirement: Output directory resolution

The system SHALL resolve the configured output directory by defaulting an empty value to `~/Pictures/genifer`, expanding a leading `~` to the user's home directory, accepting absolute paths as-is, and validating writability via a temporary probe file before committing a new save location.

#### Scenario: Default output directory

- **WHEN** no custom save location has been configured
- **THEN** generated images are saved under `~/Pictures/genifer`

#### Scenario: Tilde path expansion

- **WHEN** the user sets the save location to `~/Desktop/renders`
- **THEN** images are saved under the expanded home directory path

### Requirement: Daily pricing cache

The system SHALL cache fetched per-model pricing classifications on disk for 24 hours. Within the TTL, the app SHALL reuse cached prices without refetching pricing endpoints for models already present in the cache.

#### Scenario: Warm pricing cache reused

- **WHEN** the app launches within 24 hours of a previous pricing fetch
- **THEN** cached prices are displayed immediately without re-requesting pricing endpoints

#### Scenario: Stale pricing cache refreshed

- **WHEN** the cached pricing snapshot is older than 24 hours or absent
- **THEN** the app refreshes model pricing in the background while keeping the UI interactive
