#pragma once
#include <QtCore/QObject>
#include <QtCore/QString>
#include <memory>

namespace PreForm {
// Pinned ProjectCommand ABI: destructor/run/undo/name. The QObject runner
// adds owning submission and borrowed execution at vtable slots 0x60/0x68.
class ProjectCommand {
  public:
    virtual ~ProjectCommand() = default;
    virtual void run(void *, void *) = 0;
    virtual void undo(void *, void *) = 0;
    virtual QString name() const = 0;
};
class ProjectCommandRunner : public QObject {
  public:
    virtual void submit(std::unique_ptr<ProjectCommand>) = 0;
    virtual void execute(const ProjectCommand &) = 0;
};
static_assert(sizeof(std::unique_ptr<ProjectCommand>) == sizeof(void *));
static_assert(sizeof(ProjectCommandRunner) == sizeof(QObject));
} // namespace PreForm
