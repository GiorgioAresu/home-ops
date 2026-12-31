# Network

## Initial setup

For this to work you need access to the APIs, which means a basic working configuration with certificates.

Have a look at `../travel-router` for inspiration

## Variables

Secret values are `op://` references in `.env.1pass`; plain values are in the gitignored `credentials.auto.tfvars`. Run `just terraform plan network` or `op run --env-file=.env.1pass -- terraform plan`. See `../README.md`.
