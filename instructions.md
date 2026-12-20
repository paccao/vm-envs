Your task is to architect and configure a project used for spinning up virtual machines, and configuring those environments

The end result I want to achieve is a project with support for multiple modules that I use as a development environment.
The reason I want it this way and not directly on my host OS is that I want to isolate the env as much as possible.
I plan on running an LLM inside of the VM and I don't want it to run destructive shell commands,
read sensitive files on my filesystem, get out secrets or SSH keys for example.
But skip the software installations for now, just focus on the VM setup for now.

DONT write any code or configuration right away, following a PLAN, IMPLEMENT, ITERATE approach will yield the best results.

Focus on making the scripts easy to maintain and understand over making cleaver, complicated implementations.

Project structure should be something like this:

```
/
    mise.toml
    .venv/
    .gitignore
    isos/ # (if needed)
    config/
    scripts/
```

Task:

1. Investigate what tooling is best for spinning up a VM declaratively on Linux with mise-en-place for dev tooling.
2. Investigate which OS for the VM would be the best for creating a declarative, reproducible environment that works on
   multiple different linux host machines.
3. Plan your approach for implementing the VM using mise. Use what tooling you chose in the first task. Tell me about your plan, give me options id needed and if I have objections, iterate until I say OK.
4. Implement the plan that we have agreed on. Again, if you find a reason to change your approach, or encounter a problem that wasn't planned; Ask me about it and we iterate together.

- I want everything declarative and defined in git, so don't run any one-off commands.
- Use mise-en-place to configure local tools that needs to be installed on the host OS.
- Use NixOS for the guest OS configuration.
- Any scripts created should be idempotent - they can be run multiple times and will end up with the same end result.

Think of the configuration of one VM and the associated configuration and scripts as a module.

- I want to use different VMs for different purposes in the future.
- Put the developer tools in a virtual environment, like python projects to isolate my HOST os dependencies from this project.
- Automatically loads the declared tools into my PATH when I enter the directory of the project.
- I want a mise task (script) to easily set up the root environment, install qemu and dependencies.
- I want another task to spin up a specific module (start that VM, copy over a given mise config for that env, install mise in that env etc.
- I want a task to list all modules (started and stopped)
- I want a task to stop a VM and keep the persisted data.
- I want a task to stop all VMs and keep all persisted data.
- I want another to tear down a specific module and delete the data. Prompt the user for a confirmation.
- I want another for tearing down all modules and delete all their data. Prompt the user for a confirmation.
- I want a self-destruct task that both tears down modules, deletes their persisted data and uninstalls all HOST-level mise tooling.
