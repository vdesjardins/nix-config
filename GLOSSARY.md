# Falcon incident response

The words used for handling problems on the falcon server.

## Language

**Alert**:
A condition Grafana reports as firing or resolved.

**Incident**:
A problem worth investigating, raised by a critical **Alert** or by the owner. It
stays open until the owner closes it, even if the **Alert** clears.

**Investigator**:
The unattended agent that examines an **Incident** and cannot change falcon.

**Findings**:
The **Investigator**'s written account of an **Incident**: evidence, diagnosis
and next steps.

**Fixer**:
The agent the owner starts and supervises to repair an **Incident**. It can
change falcon.
_Avoid_: Resolver
