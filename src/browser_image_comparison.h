#pragma once

#include <array>
#include <functional>
#include <memory>
#include <utility>

struct Image;

// The comparison follows bridge submissions independently of decode completion and display order.
class BrowserImageComparison
{
    struct Submission
    {
        bool                 preferred = false;
        bool                 finished  = false;
        std::weak_ptr<Image> image;
    };

    using Pair = std::array<std::shared_ptr<Submission>, 2>;
    Pair m_recent{}, m_requested{};

public:
    using Images = std::array<std::shared_ptr<Image>, 2>;

    std::function<void(std::shared_ptr<Image>)> submit(bool preferred)
    {
        auto submission = std::make_shared<Submission>();
        submission->preferred = preferred;
        m_recent              = {m_recent[1], submission};
        return [submission](std::shared_ptr<Image> image)
        {
            submission->image    = image;
            submission->finished = true;
        };
    }

    void request() { m_requested = m_recent[0] ? m_recent : Pair{}; }

    Images take_ready_pair()
    {
        if (!m_requested[0] || !m_requested[0]->finished || !m_requested[1]->finished)
            return {};

        Images images{m_requested[0]->image.lock(), m_requested[1]->image.lock()};
        // If exactly one image was requested as current, respect it. Otherwise use submission order.
        if (!m_requested[0]->preferred && m_requested[1]->preferred)
            std::swap(images[0], images[1]);
        m_requested = {};
        return images[0] && images[1] ? images : Images{};
    }

    void clear()
    {
        m_recent    = {};
        m_requested = {};
    }
};
