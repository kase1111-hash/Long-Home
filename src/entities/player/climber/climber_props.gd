class_name ClimberProps
extends RefCounted
## How the things a climber carries lie in the hand.
##
## A prop is modelled as it is used standing up: its origin where it is usually
## gripped, its shaft hanging down along -y, its business end (a pick, a blade)
## toward -z. In a fist the shaft of a hammer lies along z with its top on the
## thumb's side (-z), so most props are tipped over by a quarter turn to be held.


## The axe by its head, like the knob of a stick: shaft down, pick forward
const AXE_BY_HEAD := Transform3D.IDENTITY

## Along the fist, top at the thumb: poles, a shovel, a probe
const UPRIGHT := Transform3D(Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 1.0, 0.0), Vector3.ZERO)

## From an axe's head to the point of its spike (m)
const AXE_LENGTHS := {&"axe_50": 0.50, &"axe_60": 0.60, &"axe_70": 0.70}
