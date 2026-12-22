# render_layout.py - render the final sky130 GDS to PNG images with KLayout (batch mode, no GUI)
#
# Run inside the LibreLane nix-shell, from ~/crc_accel:
#   klayout -zz -r impl/render_layout.py
#
# Writes impl/results/final/images/: layout_full.png, layout_routing.png,
# layout_upper_metals.png, layout_zoom_routing.png and layout_cells.png

import glob
import os

import pya

home = os.path.expanduser("~")
gds = os.path.join(home, "crc_accel/impl/results/final/crc_accelerator_top.gds")
outdir = os.path.join(home, "crc_accel/impl/results/final/images")
lyps = glob.glob(os.path.join(home, ".ciel/ciel/sky130/versions/*/sky130A/libs.tech/klayout/tech/sky130A.lyp"))
os.makedirs(outdir, exist_ok=True)

# sky130 drawing layers (GDS layer/datatype)
DEVICE = {(65, 20), (65, 44), (66, 20), (66, 44)}                      # diff, tap, poly, licon
LOCAL = {(67, 20), (67, 44)}                                            # li1, mcon
METAL1 = {(68, 20), (68, 44)}                                           # met1, via
UPPER = {(69, 20), (69, 44), (70, 20), (70, 44), (71, 20), (71, 44), (72, 20)}  # met2..met5 and vias

view = pya.LayoutView()
view.load_layout(gds, True)
if lyps:
    view.load_layer_props(lyps[0])
    print("layer colours:", lyps[0])
else:
    print("sky130A.lyp not found: using KLayout default colours")
view.max_hier()
view.set_config("background-color", "#000000")
view.set_config("grid-visible", "false")
view.set_config("text-visible", "false")
view.set_config("cell-box-visible", "false")

top = view.active_cellview().cell
bbox = top.dbbox()
print("top cell:", top.name, "size: %.1f x %.1f um" % (bbox.width(), bbox.height()))


def show_only(keep):
    """keep = None shows every layer; else a set of (layer, datatype) to show."""
    it = view.begin_layers()
    while not it.at_end():
        lp = it.current()
        if not lp.has_children():
            src = (lp.source_layer, lp.source_datatype)
            lp.visible = True if keep is None else (src in keep)
            view.set_layer_properties(it, lp)
        it.next()


def save(name, box, size):
    path = os.path.join(outdir, name)
    view.save_image_with_options(path, size, size, 0, 2, 0, box, False)
    print("wrote", path)


cx, cy = bbox.center().x, bbox.center().y
side = min(bbox.width(), bbox.height())
full = bbox.enlarged(bbox.width() * 0.01, bbox.height() * 0.01)


def around(frac):
    h = side * frac / 2
    return pya.DBox(cx - h, cy - h, cx + h, cy + h)


# 1. whole chip, all drawing layers (no wells or implants)
show_only(DEVICE | LOCAL | METAL1 | UPPER)
save("layout_full.png", full, 2400)
# 2. whole chip, routing only: metal 1 to metal 5
show_only(METAL1 | UPPER)
save("layout_routing.png", full, 2400)
# 3. whole chip, upper metals: met2 to met5 and the power grid
show_only(UPPER)
save("layout_upper_metals.png", full, 2400)
# 4. mid zoom (about 85 um square), routing
show_only(METAL1 | UPPER)
save("layout_zoom_routing.png", around(0.2), 2000)
# 5. close-up (about 25 um square), standard cells: diffusion, poly, local interconnect, metal 1
show_only(DEVICE | LOCAL | METAL1)
save("layout_cells.png", around(0.06), 2000)
