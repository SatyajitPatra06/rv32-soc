# Used while placing and routing: the sign-off constraints plus a tighter slew
# limit, so that estimation error before routing does not become a violation.
source $::env(DESIGN_DIR)/soc_core.sdc
set_max_transition 0.75 [current_design]
