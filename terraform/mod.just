set default-list
set default-script
set quiet
set script-interpreter := ['bash', '-euo', 'pipefail']
set shell := ['bash', '-euo', 'pipefail', '-c']

# ------
# Mikrotik
# ------
[doc('Upgrade Mikrotik RouterOS version')]
mikrotik-upgrade ip:
    ssh {{ ip }} '/system package update check-for-updates once; :delay 3s; :if ([/system/package/update/get status] = "New version is available") do={/system/package/update/install} else={:put "No new version available"}'

# ---------
# Terraform
# ---------
# Stacks with a .env.1pass file resolve their op:// references with op run.
# santu has no .env.1pass file and runs terraform directly.

[doc('Initialize a terraform stack (network, santu, travel-router)')]
init stack:
    cd {{ stack }} && if [ -f .env.1pass ]; then op run --env-file=.env.1pass -- terraform init; else terraform init; fi

[doc('Plan a terraform stack')]
plan stack:
    cd {{ stack }} && if [ -f .env.1pass ]; then op run --env-file=.env.1pass -- terraform plan; else terraform plan; fi

[doc('Apply a terraform stack')]
apply stack:
    cd {{ stack }} && if [ -f .env.1pass ]; then op run --env-file=.env.1pass -- terraform apply; else terraform apply; fi
