#include "webspace/core/logic.hpp"

#include "webspace/core/canvas.hpp"

#include <flatbuffers/flatbuffers.h>
#include <yyjson.h>

#include <limits>

#include "webspace/proto/contract_generated.h"
#include "webspace/proto/webspace_generated.h"

namespace webspace::core {

namespace wp = webspace::proto;

namespace {

JsonValue from_yyjson(yyjson_val* v, int depth, int max_depth) {
    JsonValue out;
    if (!v || depth > max_depth) return out;
    switch (yyjson_get_type(v)) {
        case YYJSON_TYPE_BOOL:
            out.kind = JsonValue::Kind::Bool;
            out.boolean = yyjson_get_bool(v);
            break;
        case YYJSON_TYPE_NUM:
            out.kind = JsonValue::Kind::Number;
            out.number = yyjson_get_num(v);
            out.integer = !yyjson_is_real(v);
            if (yyjson_is_sint(v)) {
                out.whole = yyjson_get_sint(v);
            } else if (yyjson_is_uint(v)) {
                // Past int64 it stays exact only as a double.
                const uint64_t u = yyjson_get_uint(v);
                out.integer = u <= uint64_t(std::numeric_limits<int64_t>::max());
                out.whole = out.integer ? int64_t(u) : 0;
            }
            break;
        case YYJSON_TYPE_STR:
            out.kind = JsonValue::Kind::Text;
            out.text.assign(yyjson_get_str(v), yyjson_get_len(v));
            break;
        case YYJSON_TYPE_ARR: {
            out.kind = JsonValue::Kind::List;
            out.items.reserve(yyjson_arr_size(v));
            size_t i, n;
            yyjson_val* item;
            yyjson_arr_foreach(v, i, n, item) out.items.push_back(from_yyjson(item, depth + 1, max_depth));
            break;
        }
        case YYJSON_TYPE_OBJ: {
            out.kind = JsonValue::Kind::Map;
            out.keys.reserve(yyjson_obj_size(v));
            out.items.reserve(yyjson_obj_size(v));
            size_t i, n;
            yyjson_val *key, *val;
            yyjson_obj_foreach(v, i, n, key, val) {
                out.keys.emplace_back(yyjson_get_str(key), yyjson_get_len(key));
                out.items.push_back(from_yyjson(val, depth + 1, max_depth));
            }
            break;
        }
        default:
            break;
    }
    return out;
}

// Depth check before building anything: yyjson itself has no nesting limit
// and from_yyjson recurses.
bool too_deep(std::string_view json, int max_depth) {
    int depth = 0;
    bool in_string = false, escaped = false;
    for (const char c : json) {
        if (in_string) {
            if (escaped) {
                escaped = false;
            } else if (c == '\\') {
                escaped = true;
            } else if (c == '"') {
                in_string = false;
            }
        } else if (c == '"') {
            in_string = true;
        } else if (c == '[' || c == '{') {
            if (++depth > max_depth) return true;
        } else if (c == ']' || c == '}') {
            --depth;
        }
    }
    return false;
}

std::string str(const flatbuffers::String* s) {
    return s ? s->str() : std::string();
}

std::vector<LogicNamed> named(const flatbuffers::Vector<flatbuffers::Offset<wp::LogicValue>>* vs) {
    std::vector<LogicNamed> out;
    if (!vs) return out;
    out.reserve(vs->size());
    for (const auto* v : *vs) {
        if (!v || !v->name()) continue;
        out.push_back({v->name()->str(), v->json() ? JsonValue::parse(v->json()->string_view()) : JsonValue{}});
    }
    return out;
}

const wp::Envelope* verified(std::span<const uint8_t> frame) {
    flatbuffers::Verifier verifier(frame.data(), frame.size());
    if (frame.size() < 8 || !wp::EnvelopeBufferHasIdentifier(frame.data()) || !wp::VerifyEnvelopeBuffer(verifier)) {
        return nullptr;
    }
    return wp::GetEnvelope(frame.data());
}

}  // namespace

JsonValue JsonValue::parse(std::string_view json) {
    return parse(json, kMaxBytes, kMaxDepth);
}

JsonValue JsonValue::parse(std::string_view json, size_t max_bytes, int max_depth) {
    if (json.size() > max_bytes || too_deep(json, max_depth)) return {};
    yyjson_doc* doc = yyjson_read(json.data(), json.size(), 0);
    if (!doc) return {};
    JsonValue out = from_yyjson(yyjson_doc_get_root(doc), 0, max_depth);
    yyjson_doc_free(doc);
    return out;
}

const char* to_string(LogicEffectKind k) {
    switch (k) {
        case LogicEffectKind::Toast:
            return "toast";
        case LogicEffectKind::Chat:
            return "chat";
        case LogicEffectKind::Sound:
            return "sound";
        case LogicEffectKind::Teleport:
            return "teleport";
        case LogicEffectKind::Portal:
            return "portal";
        case LogicEffectKind::Unknown:
            break;
    }
    return "unknown";
}

std::shared_ptr<const LogicUpdate> decode_logic_state(std::span<const uint8_t> frame) {
    const wp::Envelope* env = verified(frame);
    const wp::LogicState* s = env ? env->message_as_LogicState() : nullptr;
    if (!s) return nullptr;
    auto u = std::make_shared<LogicUpdate>();
    u->full = s->full();
    u->paused = s->paused();
    u->vars = named(s->vars());
    if (const auto* ps = s->players()) {
        for (const auto* p : *ps) {
            if (p) u->players.push_back({p->id(), named(p->vars())});
        }
    }
    if (const auto* g = s->gone()) u->gone.assign(g->begin(), g->end());
    if (const auto* ms = s->machines()) {
        for (const auto* m : *ms) {
            if (m && m->name()) u->machines.push_back({m->name()->str(), str(m->state())});
        }
    }
    if (const auto* ts = s->timers()) {
        for (const auto* t : *ts) {
            if (t && t->name()) u->timers.push_back({t->name()->str(), t->running(), t->end_us()});
        }
    }
    if (const auto* ts = s->things()) {
        for (const auto* t : *ts) {
            if (!t || !t->name()) continue;
            LogicThingState th;
            th.name = t->name()->str();
            th.visible = t->visible();
            if (t->has_pos() && t->pos()) {
                th.has_pos = true;
                th.pos[0] = t->pos()->x();
                th.pos[1] = t->pos()->y();
                th.pos[2] = t->pos()->z();
                th.move_seconds = t->move_seconds();
                th.move_start_us = t->move_start_us();
            }
            th.anim = str(t->anim());
            th.loop = t->loop();
            th.anim_start_us = t->anim_start_us();
            u->things.push_back(std::move(th));
        }
    }
    if (const auto* ls = s->lights()) {
        for (const auto* l : *ls) {
            if (!l || !l->name()) continue;
            u->lights.push_back({l->name()->str(), l->on(), str(l->color()), l->has_energy() ? l->energy() : -1.0f});
        }
    }
    if (const auto* ps = s->panes()) {
        for (const auto* p : *ps) {
            if (p && p->name()) u->panes.push_back({p->name()->str(), p->visible(), p->personal(), named(p->data())});
        }
    }
    if (const auto* ps = s->portals()) {
        for (const auto* p : *ps) {
            if (p && p->name()) u->portals.push_back({p->name()->str(), p->active()});
        }
    }
    if (const auto* ns = s->npcs()) {
        for (const auto* n : *ns) {
            if (!n || !n->name()) continue;
            LogicNpcState x;
            x.name = n->name()->str();
            x.visible = n->visible();
            x.avatar = str(n->avatar());
            if (const auto* p = n->pos()) {
                x.pos[0] = p->x();
                x.pos[1] = p->y();
                x.pos[2] = p->z();
            }
            x.yaw = n->yaw();
            if (const auto* r = n->route()) {
                x.route.reserve(r->size());
                for (const auto* p : *r) x.route.push_back({p->x(), p->y(), p->z()});
            }
            x.route_start_us = n->route_start_us();
            x.speed = n->speed();
            x.gesture = str(n->gesture());
            x.gesture_start_us = n->gesture_start_us();
            x.say = str(n->say());
            x.say_start_us = n->say_start_us();
            u->npcs.push_back(std::move(x));
        }
    }
    if (const auto* ss = s->sets()) {
        for (const auto* st : *ss) {
            if (!st || !st->name()) continue;
            LogicSetState x;
            x.name = st->name()->str();
            x.full = st->full();
            if (const auto* items = st->items()) {
                x.items.reserve(items->size());
                for (const auto* it : *items) {
                    if (it) x.items.push_back({it->index(), str(it->model()), str(it->label())});
                }
            }
            u->sets.push_back(std::move(x));
        }
    }
    if (const auto* cs = s->canvases()) {
        for (const auto* c : *cs) {
            if (!c || !c->name()) continue;
            LogicCanvasState x;
            x.name = c->name()->str();
            x.rev = c->rev();
            x.size = {c->size_x(), c->size_y(), c->size_z()};
            if (c->has_cells() && c->cells()) {
                const size_t n = size_t(x.size[0]) * x.size[1] * x.size[2];
                const std::span<const uint8_t> rle(c->cells()->data(), c->cells()->size());
                // Bad runs or a bad size: keep the flags, wait for good cells.
                x.has_cells = n > 0 && x.size[0] <= contract::kMaxCanvasSide && x.size[1] <= contract::kMaxCanvasSide &&
                              x.size[2] <= contract::kMaxCanvasSide && decode_canvas_cells(rle, n, x.cells);
                if (!x.has_cells) x.cells.clear();
            }
            x.can_build = c->can_build();
            x.mine = c->mine();
            x.ghost = str(c->ghost());
            x.label = str(c->label());
            x.owner = str(c->owner());
            u->canvases.push_back(std::move(x));
        }
    }
    return u;
}

bool decode_logic_effect(std::span<const uint8_t> frame, LogicEffectData& out) {
    const wp::Envelope* env = verified(frame);
    const wp::LogicEffect* e = env ? env->message_as_LogicEffect() : nullptr;
    if (!e) return false;
    const auto k = static_cast<uint8_t>(e->kind());
    out.kind =
        k <= static_cast<uint8_t>(LogicEffectKind::Portal) ? static_cast<LogicEffectKind>(k) : LogicEffectKind::Unknown;
    out.text = str(e->text());
    out.name = str(e->name());
    out.url = str(e->url());
    return true;
}

bool decode_logic_canvas_edits(std::span<const uint8_t> frame, std::vector<LogicCanvasBatchData>& out) {
    out.clear();
    const wp::Envelope* env = verified(frame);
    const wp::LogicCanvasEdits* e = env ? env->message_as_LogicCanvasEdits() : nullptr;
    if (!e) return false;
    if (const auto* bs = e->batches()) {
        out.reserve(bs->size());
        for (const auto* b : *bs) {
            if (!b || !b->canvas()) continue;
            LogicCanvasBatchData x;
            x.canvas = b->canvas()->str();
            x.rev = b->rev();
            x.by = b->by();
            x.seq = b->seq();
            if (const auto* ed = b->edits()) {
                if (ed->size() % contract::kBuildEditBytes != 0) continue;
                x.edits.assign(ed->begin(), ed->end());
            }
            out.push_back(std::move(x));
        }
    }
    return true;
}

}  // namespace webspace::core
