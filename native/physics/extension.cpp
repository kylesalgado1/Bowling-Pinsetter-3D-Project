#include "drive.hpp"
#include "circulation.hpp"
#include "transfer.hpp"
#include "upper_belt.hpp"
#include "pickup.hpp"
#include "belt.hpp"
#include "jaws.hpp"
#include "overflow.hpp"
#include "return.hpp"
#include "bodies.hpp"
#include "ball.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/classes/ref_counted.hpp>

using namespace godot;

namespace {
void initialize(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
    GDREGISTER_CLASS(GsDrive);
    GDREGISTER_CLASS(GsLinkage);
    GDREGISTER_CLASS(GsCirculation);
    GDREGISTER_CLASS(GsTransfer);
    GDREGISTER_CLASS(GsUpperBelt);
    GDREGISTER_CLASS(GsPickup);
    GDREGISTER_CLASS(GsBelt);
    GDREGISTER_CLASS(GsJaws);
    GDREGISTER_CLASS(GsOverflow);
    GDREGISTER_CLASS(GsReturn);
    GDREGISTER_CLASS(GsBodies);
    GDREGISTER_CLASS(GsBall);
    GDREGISTER_CLASS(GsPinSupport);
}
void terminate(ModuleInitializationLevel) {}
}

extern "C" GDExtensionBool GDE_EXPORT gs_physics_init(
    GDExtensionInterfaceGetProcAddress get_proc, GDExtensionClassLibraryPtr library,
    GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init(get_proc, library, initialization);
    init.register_initializer(initialize);
    init.register_terminator(terminate);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
