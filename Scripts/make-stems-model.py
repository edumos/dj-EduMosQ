#!/usr/bin/env python3
"""Builds App/Models/StemSeparator.mlpackage from Deezer's Spleeter "4stems" model.

The model (MIT licence, Copyright (c) 2019-present Deezer SA) is four U-Nets,
one per part: vocals, drums, bass and other. Each takes the magnitude
spectrogram of a stretch of stereo music, 512 frames by 1024 bins, and
gives its estimate of the part's spectrogram. This script rebuilds the
network as published in spleeter/model/functions/unet.py, fills it with the
published weights and writes it out for Core ML with the four estimates side
by side: input "mix" [1, 512, 1024, 2], output "stems" [1, 512, 1024, 8]
(vocals L R, drums L R, bass L R, other L R).

Needs tensorflow, coremltools and numpy; the app itself needs none of them.

  Scripts/make-stems-model.py <folder with the unpacked 4stems.tar.gz> [--check]

The archive is https://github.com/deezer/spleeter/releases/download/v1.4.0/4stems.tar.gz
sha256 3adb4a50ad4eb18c7c4d65fcf4cf2367a07d48408a5eb7d03cd20067429dfaa8
`--check` compares the rebuilt network with the published graph on the same
input before writing anything.
"""
import os
import pathlib
import sys

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "3")
import numpy as np
import tensorflow as tf

FRAMES, BINS = 512, 1024
FILTERS = [16, 32, 64, 128, 256, 512]
PARTS = ["vocals", "drums", "bass", "other"]
ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "App" / "Models" / "StemSeparator.mlpackage"


def numbered(name, index):
    """How TensorFlow 1 named the layers: conv2d, conv2d_1, conv2d_2…"""
    return name if index == 0 else f"{name}_{index}"


def unet(mix, part, weights):
    """One instrument's network, as in Spleeter's apply_unet with ELU."""
    layers = tf.keras.layers
    convolution, transposed, normalisation = [0], [0], [0]

    def conv(x, filters, kernel=(5, 5), strides=(2, 2), **more):
        name = numbered("conv2d", 7 * part + convolution[0])
        convolution[0] += 1
        layer = layers.Conv2D(filters, kernel, strides=strides, padding="same", name=name, **more)
        y = layer(x)
        layer.set_weights([weights(f"{name}/kernel"), weights(f"{name}/bias")])
        return y

    def deconv(x, filters):
        name = numbered("conv2d_transpose", 6 * part + transposed[0])
        transposed[0] += 1
        layer = layers.Conv2DTranspose(filters, (5, 5), strides=(2, 2), padding="same", name=name)
        y = layer(x)
        layer.set_weights([weights(f"{name}/kernel"), weights(f"{name}/bias")])
        return layers.ELU(name=name + "_elu")(y)

    def norm(x):
        name = numbered("batch_normalization", 12 * part + normalisation[0])
        normalisation[0] += 1
        layer = layers.BatchNormalization(axis=-1, epsilon=1e-3, name=name)
        y = layer(x)
        layer.set_weights([weights(f"{name}/{v}") for v in ("gamma", "beta", "moving_mean", "moving_variance")])
        return y

    down = []
    x = mix
    for index, filters in enumerate(FILTERS):
        x = conv(x, filters)
        down.append(x)  # the skip connections take the convolution itself
        x = layers.ELU(name=f"down_elu_{part}_{index}")(norm(x))
    x = down[-1]  # the last activation is not used
    for index, filters in enumerate([256, 128, 64, 32, 16, 1]):
        x = norm(deconv(x, filters))  # dropout does nothing outside training
        if index < 5:
            x = layers.Concatenate(axis=-1, name=f"merge_{part}_{index}")([down[4 - index], x])
    mask = conv(x, 2, kernel=(4, 4), strides=(1, 1), dilation_rate=(2, 2), activation="sigmoid")
    return layers.Multiply(name=f"estimate_{PARTS[part]}")([mask, mix])


def build(checkpoint):
    reader = tf.train.load_checkpoint(checkpoint)
    mix = tf.keras.Input(shape=(FRAMES, BINS, 2), batch_size=1, name="mix")
    estimates = [unet(mix, part, reader.get_tensor) for part in range(len(PARTS))]
    stems = tf.keras.layers.Concatenate(axis=-1, name="stems")(estimates)
    return tf.keras.Model(mix, stems, name="stem_separator")


def published(folder, mix):
    """What the published graph answers for the same spectrogram."""
    v1 = tf.compat.v1
    graph = tf.Graph()
    with graph.as_default(), v1.Session(graph=graph) as session:
        saver = v1.train.import_meta_graph(str(folder / "model.meta"), clear_devices=True)
        saver.restore(session, str(folder / "model"))
        # The networks read the spectrogram cut to its first 1024 bins.
        entry = graph.get_operation_by_name("conv2d/Conv2D").inputs[0]
        for part in range(1, len(PARTS)):  # all four read the same tensor
            assert graph.get_operation_by_name(f"conv2d_{7 * part}/Conv2D").inputs[0] is entry
        outputs = [graph.get_tensor_by_name(f"{part}_spectrogram/mul:0") for part in PARTS]
        return np.concatenate(session.run(outputs, feed_dict={entry: mix}), axis=-1)


def check(folder, model):
    """The rebuilt network must answer what the published one does."""
    random = np.random.default_rng(7)
    # Something shaped like music: louder at the bottom, changing in time.
    mix = random.random((1, FRAMES, BINS, 2), dtype=np.float32) ** 3
    mix *= np.linspace(30.0, 0.5, BINS, dtype=np.float32)[None, None, :, None]
    mix *= (0.2 + random.random((1, FRAMES, 1, 1), dtype=np.float32))
    expected = published(folder, mix)
    answer = model.predict(mix, verbose=0)
    worst = float(np.max(np.abs(answer - expected)))
    scale = float(np.max(np.abs(expected)))
    print(f"largest difference {worst:.3g} against values up to {scale:.3g}")
    for index, part in enumerate(PARTS):
        share = float(np.sum(expected[..., 2 * index:2 * index + 2] ** 2) / np.sum(expected ** 2))
        print(f"  {part}: {share:.1%} of the energy")
    if not worst < 1e-3 * scale:
        sys.exit("the rebuilt network does not match the published one")


def convert(model):
    import coremltools as ct

    # As a plain TensorFlow function: the converter does not know Keras 3.
    function = tf.function(lambda mix: tf.identity(model(mix, training=False), name="stems"))
    concrete = function.get_concrete_function(tf.TensorSpec((1, FRAMES, BINS, 2), tf.float32, name="mix"))
    converted = ct.convert(
        [concrete],
        source="tensorflow",
        convert_to="mlprogram",
        inputs=[ct.TensorType(name="mix", shape=(1, FRAMES, BINS, 2), dtype=np.float32)],
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS17,
    )
    # The converter names the output after a node of the graph: give it ours.
    spec = converted.get_spec()
    print("inputs", [i.name for i in spec.description.input], "outputs", [o.name for o in spec.description.output])
    ct.utils.rename_feature(spec, spec.description.output[0].name, "stems")
    converted = ct.models.MLModel(spec, weights_dir=converted.weights_dir, skip_model_load=True)
    converted.author = "Deezer Research (Spleeter 4stems); converted for this app"
    converted.license = "MIT License. Copyright (c) 2019-present, Deezer SA."
    converted.short_description = "Estimates vocals, drums, bass and other from a stereo magnitude spectrogram."
    converted.save(str(OUTPUT))
    print("written", OUTPUT)


def main():
    folder = pathlib.Path(sys.argv[1])
    model = build(str(folder / "model"))
    print("parameters:", model.count_params())
    if "--check" in sys.argv:
        check(folder, model)
    if "--no-write" not in sys.argv:
        convert(model)


if __name__ == "__main__":
    main()
