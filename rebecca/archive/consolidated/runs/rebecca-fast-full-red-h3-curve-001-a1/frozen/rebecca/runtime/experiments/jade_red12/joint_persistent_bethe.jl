import JadeJcade

# Compatibility alias for the retained experiment runners. The implementation
# now lives in the package receiver core so the experiment layer only selects
# it and records evidence.
const JointPersistentBethe = JadeJcade.ReceiverCore.PersistentEdge
